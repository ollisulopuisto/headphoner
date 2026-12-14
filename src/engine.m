#import "engine.h"
#import <CoreAudio/CATapDescription.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/IOKitKeys.h>
#include <math.h>
#include <stdatomic.h>
#include <unistd.h>
#include <string.h>
#include <stdio.h>
#include <stdarg.h>

static bool debug;
void JPSetDebug(bool enabled) {debug=enabled;}
void JPDebug(const char *fmt, ...) {
    if(!debug) return;
    va_list ap; va_start(ap,fmt); fputs("[Headphoner] ",stderr); vfprintf(stderr,fmt,ap); va_end(ap); fputc('\n',stderr); fflush(stderr);
}

static AudioObjectPropertyAddress address(AudioObjectPropertySelector selector,AudioObjectPropertyScope scope) {
    return (AudioObjectPropertyAddress){selector,scope,kAudioObjectPropertyElementMain};
}
static OSStatus readprop(AudioObjectID obj, AudioObjectPropertySelector selector, AudioObjectPropertyScope scope, UInt32 n, void *value) {
    AudioObjectPropertyAddress a=address(selector,scope);
    return AudioObjectGetPropertyData(obj,&a,0,NULL,&n,value);
}
AudioDeviceID JPDefaultOutput(void) {
    AudioDeviceID v=0;
    readprop(kAudioObjectSystemObject,kAudioHardwarePropertyDefaultOutputDevice,kAudioObjectPropertyScopeGlobal,sizeof v,&v);
    return v;
}
BOOL JPBuiltinOutput(AudioDeviceID d) {
    UInt32 t=0;
    return d && !readprop(d,kAudioDevicePropertyTransportType,kAudioObjectPropertyScopeGlobal,sizeof t,&t) && t==kAudioDeviceTransportTypeBuiltIn;
}
double JPSampleRate(AudioDeviceID d) {
    Float64 r=0;
    readprop(d,kAudioDevicePropertyNominalSampleRate,kAudioObjectPropertyScopeGlobal,sizeof r,&r);
    return r;
}
NSString *JPJackMode(void) {
    io_iterator_t it=IO_OBJECT_NULL;
    if(IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("AppleCS42L84Audio"),&it)!=KERN_SUCCESS) return nil;
    NSString *mode=nil;
    io_object_t entry;
    while((entry=IOIteratorNext(it))) {
        CFTypeRef ref=IORegistryEntryCreateCFProperty(entry,CFSTR("DCIDMode"),kCFAllocatorDefault,0);
        IOObjectRelease(entry);
        if(ref) {
            id value=CFBridgingRelease(ref);
            if([value isKindOfClass:[NSString class]]) {
                if(mode && ![mode isEqualToString:value]) {mode=nil; break;}
                mode=value;
            }
        }
    }
    IOObjectRelease(it);
    return mode;
}

typedef struct { DSP eq; float fade, step; _Atomic bool invalid, wet; _Atomic unsigned long callbacks,signalCallbacks,outputSignalCallbacks; _Atomic unsigned inFrames,outFrames,inBuffers,outBuffers; } Render;
typedef struct { float *l,*r; unsigned stride,n; } Stereo;
static Stereo view(const AudioBufferList *x) {
    if(!x) return (Stereo){0};
    if(x->mNumberBuffers==1) {
        AudioBuffer a=x->mBuffers[0];
        if(a.mNumberChannels==2 && a.mData && a.mDataByteSize && !(a.mDataByteSize%(2*sizeof(float)))) {
            float *p=a.mData; return (Stereo){p,p+1,2,a.mDataByteSize/(2*sizeof(float))};
        }
    } else if(x->mNumberBuffers==2) {
        const AudioBuffer *a=x->mBuffers,*b=a+1;
        if(a->mNumberChannels==1 && b->mNumberChannels==1 && a->mData && b->mData && a->mDataByteSize && a->mDataByteSize==b->mDataByteSize && !(a->mDataByteSize%sizeof(float)))
            return (Stereo){a->mData,b->mData,1,a->mDataByteSize/sizeof(float)};
    }
    return (Stereo){0};
}
static OSStatus audioIO(AudioObjectID device,const AudioTimeStamp *now,const AudioBufferList *input,const AudioTimeStamp *inputTime,AudioBufferList *output,const AudioTimeStamp *outputTime,void *opaque) {
    (void)device;(void)now;(void)inputTime;(void)outputTime;
    Render *state=opaque;
    Stereo in=view(input), out=view(output);
    atomic_store_explicit(&state->inFrames,in.n,memory_order_relaxed);
    atomic_store_explicit(&state->outFrames,out.n,memory_order_relaxed);
    atomic_store_explicit(&state->inBuffers,input?input->mNumberBuffers:0,memory_order_relaxed);
    atomic_store_explicit(&state->outBuffers,output?output->mNumberBuffers:0,memory_order_relaxed);
    if(in.n==0 || in.n!=out.n) {
        // Deliberately emit silence for an unsupported layout instead of misreading samples.
        // The UI watchdog then shuts the tap, restoring the unprocessed route.
        if(output) for(UInt32 i=0;i<output->mNumberBuffers;i++) { AudioBuffer *b=&output->mBuffers[i]; if(b->mData)memset(b->mData,0,b->mDataByteSize); }
        if(out.n || (output && output->mNumberBuffers)) atomic_store_explicit(&state->invalid,true,memory_order_relaxed);
        return noErr;
    }
    atomic_fetch_add_explicit(&state->callbacks,1,memory_order_relaxed);
    bool signal=false, renderedSignal=false;
    bool wet=atomic_load_explicit(&state->wet,memory_order_acquire);
    for(unsigned i=0;i<out.n;i++) {
        float l=in.l[i*in.stride],r=in.r[i*in.stride];
        if(!signal && ((isfinite(l) && fabsf(l)>1e-5f) || (isfinite(r) && fabsf(r)>1e-5f))) signal=true;
        if(!wet) { out.l[i*out.stride]=0; out.r[i*out.stride]=0; continue; }
        peq_frame(&state->eq,&l,&r);
        if(state->fade<1) state->fade=fminf(1,state->fade+state->step);
        l*=state->fade; r*=state->fade;
        if(!renderedSignal && (fabsf(l)>1e-7f || fabsf(r)>1e-7f)) renderedSignal=true;
        out.l[i*out.stride]=l; out.r[i*out.stride]=r;
    }
    if(signal) atomic_fetch_add_explicit(&state->signalCallbacks,1,memory_order_release);
    if(renderedSignal) atomic_fetch_add_explicit(&state->outputSignalCallbacks,1,memory_order_release);
    return noErr;
}

static BOOL formatOK(AudioStreamBasicDescription f) {
    unsigned word=(f.mFormatFlags & kAudioFormatFlagIsNonInterleaved) ? sizeof(float) : 2*sizeof(float);
    return f.mFormatID==kAudioFormatLinearPCM && (f.mFormatFlags & kAudioFormatFlagIsFloat) &&
        !(f.mFormatFlags & kAudioFormatFlagIsBigEndian) && f.mChannelsPerFrame==2 && f.mBitsPerChannel==32 && f.mBytesPerFrame==word;
}
static BOOL fail(NSString **error,NSString *message,OSStatus status) {
    if(error) *error=status ? [NSString stringWithFormat:@"%@ (Core Audio %d).",message,(int)status] : message;
    return NO;
}
@implementation JPEngine {
    AudioObjectID _tap,_aggregate;
    AudioDeviceIOProcID _io;
    Render _rt;
    BOOL _active;
    CATapDescription *_desc;
}
- (BOOL)active {return _active;}
- (BOOL)invalidBuffers {return atomic_load_explicit(&_rt.invalid,memory_order_relaxed);}
- (unsigned long)callbacks {return atomic_load_explicit(&_rt.callbacks,memory_order_relaxed);}
- (unsigned long)signalCallbacks {return atomic_load_explicit(&_rt.signalCallbacks,memory_order_acquire);}
- (unsigned long)outputSignalCallbacks {return atomic_load_explicit(&_rt.outputSignalCallbacks,memory_order_acquire);}
- (BOOL)wet {return atomic_load_explicit(&_rt.wet,memory_order_acquire);}
- (NSString *)bufferSummary {
    return [NSString stringWithFormat:@"paired callbacks=%lu input-signal=%lu output-signal=%lu input=%u buffers/%u frames output=%u buffers/%u frames invalid=%d",self.callbacks,self.signalCallbacks,self.outputSignalCallbacks,
      atomic_load(&_rt.inBuffers),atomic_load(&_rt.inFrames),atomic_load(&_rt.outBuffers),atomic_load(&_rt.outFrames),(int)self.invalidBuffers];
}
- (OSStatus)setMuteBehavior:(CATapMuteBehavior)mode {
    if(!_tap || !_desc) return kAudioHardwareBadObjectError;
    AudioObjectPropertyAddress a=address(kAudioTapPropertyDescription,kAudioObjectPropertyScopeGlobal);
    _desc.muteBehavior=mode;
    void *p=(__bridge void *)_desc;
    OSStatus s=AudioObjectSetPropertyData(_tap,&a,0,NULL,sizeof p,&p);
    JPDebug("set tap mute behavior=%ld => %d",(long)mode,(int)s);
    return s;
}
- (BOOL)engage:(NSString **)err {
    if(!_active || self.wet || self.invalidBuffers || self.signalCallbacks<3) return fail(err,@"The test route was not ready. Direct audio retained.",0);
    OSStatus s=[self setMuteBehavior:CATapMutedWhenTapped];
    if(s) { [self stop]; return fail(err,@"Could not safely switch to EQ. Direct audio retained",s); }
    CATapDescription *actual=nil; void *p=NULL;
    s=readprop(_tap,kAudioTapPropertyDescription,kAudioObjectPropertyScopeGlobal,sizeof p,&p);
    if(!s && p) actual=CFBridgingRelease(p);
    JPDebug("mute readback => %d behavior=%ld",(int)s,actual?(long)actual.muteBehavior:-1L);
    if(s || !actual || actual.muteBehavior!=CATapMutedWhenTapped) {
        [self stop]; return fail(err,@"Could not verify exclusive playback. Direct audio retained",s);
    }
    atomic_store_explicit(&_rt.wet,true,memory_order_release);
    return YES;
}
- (BOOL)start:(AudioDeviceID)device profile:(const Profile *)profile error:(NSString **)err {
    [self stop];
    if(!JPBuiltinOutput(device) || JPDefaultOutput()!=device) return fail(err,@"Select the built-in headphone output in Sound settings first.",0);
    Jack j=jack_mode(JPJackMode().UTF8String);
    if(j!=JACK_LOW && j!=JACK_HIGH) return fail(err,@"The jack does not report a supported headphone mode.",0);
    AudioObjectPropertyAddress sa=address(kAudioDevicePropertyStreams,kAudioObjectPropertyScopeOutput);
    UInt32 n=0; AudioStreamID stream=0; AudioStreamBasicDescription format={0};
    if(AudioObjectGetPropertyDataSize(device,&sa,0,NULL,&n) || n!=sizeof stream ||
       AudioObjectGetPropertyData(device,&sa,0,NULL,&n,&stream) ||
       readprop(stream,kAudioStreamPropertyVirtualFormat,kAudioObjectPropertyScopeGlobal,sizeof format,&format) || !formatOK(format))
        return fail(err,@"This first version needs one stereo float output stream.",0);
    CFStringRef uidRef=NULL;
    if(readprop(device,kAudioDevicePropertyDeviceUID,kAudioObjectPropertyScopeGlobal,sizeof uidRef,&uidRef) || !uidRef)
        return fail(err,@"Could not read the built-in output ID.",0);
    NSString *uid=CFBridgingRelease(uidRef);
    pid_t pid=getpid(); AudioObjectID own=0; UInt32 size=sizeof own;
    AudioObjectPropertyAddress pa=address(kAudioHardwarePropertyTranslatePIDToProcessObject,kAudioObjectPropertyScopeGlobal);
    OSStatus s=AudioObjectGetPropertyData(kAudioObjectSystemObject,&pa,sizeof pid,&pid,&size,&own);
    if(s || !own || own==kAudioObjectUnknown) return fail(err,@"Could not exclude Headphoner from the tap. No audio was rerouted.",s);
    CATapDescription *desc=[[CATapDescription alloc] initExcludingProcesses:@[@(own)] andDeviceUID:uid withStream:0];
    desc.exclusive=YES; desc.name=@"Headphoner audio"; desc.privateTap=YES; desc.muteBehavior=CATapUnmuted;
    _desc=desc;
    s=AudioHardwareCreateProcessTap(desc,&_tap);
    JPDebug("capture tap (unmuted), excluding process object=%u => %d tap=%u",own,(int)s,_tap);
    if(s || !_tap) { [self stop]; return fail(err,@"Could not create the local audio tap",s); }
    AudioStreamBasicDescription tapFormat={0};
    s=readprop(_tap,kAudioTapPropertyFormat,kAudioObjectPropertyScopeGlobal,sizeof tapFormat,&tapFormat);
    double rate=JPSampleRate(device);
    JPDebug("format: tap status=%d rate=%.0f channels=%u; device %.0f Hz channels=%u",(int)s,tapFormat.mSampleRate,tapFormat.mChannelsPerFrame,rate,format.mChannelsPerFrame);
    if(s || !formatOK(tapFormat) || fabs(tapFormat.mSampleRate-rate)>.01 || fabs(format.mSampleRate-rate)>.01) {
        [self stop]; return fail(err,@"The tap and headphone output do not share a supported stereo format",s);
    }
    char why[200];
    if(!peq_build(profile,rate,&_rt.eq,why,sizeof why)) { [self stop]; return fail(err,@(why),0); }
    atomic_store(&_rt.invalid,false); atomic_store(&_rt.callbacks,0);
    atomic_store(&_rt.wet,false); atomic_store(&_rt.signalCallbacks,0); atomic_store(&_rt.outputSignalCallbacks,0);
    atomic_store(&_rt.inFrames,0); atomic_store(&_rt.outFrames,0); atomic_store(&_rt.inBuffers,0); atomic_store(&_rt.outBuffers,0);
    _rt.fade=0; _rt.step=1.0f/(float)(rate*.012);
    NSDictionary *config=@{
      @kAudioAggregateDeviceNameKey:@"Headphoner (private)", @kAudioAggregateDeviceUIDKey:NSUUID.UUID.UUIDString,
      @kAudioAggregateDeviceMainSubDeviceKey:uid, @kAudioAggregateDeviceIsPrivateKey:@YES,
      @kAudioAggregateDeviceIsStackedKey:@NO, @kAudioAggregateDeviceTapAutoStartKey:@NO,
      @kAudioAggregateDeviceSubDeviceListKey:@[@{@kAudioSubDeviceUIDKey:uid}],
      @kAudioAggregateDeviceTapListKey:@[@{@kAudioSubTapUIDKey:desc.UUID.UUIDString,@kAudioSubTapDriftCompensationKey:@YES}]
    };
    s=AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)config,&_aggregate);
    JPDebug("create private aggregate => %d aggregate=%u",(int)s,_aggregate);
    if(!s && _aggregate) { s=AudioDeviceCreateIOProcID(_aggregate,audioIO,&_rt,&_io); JPDebug("install IO callback => %d",(int)s); }
    if(!s && _io) { JPDebug("starting aggregate (dry audio remains on)"); s=AudioDeviceStart(_aggregate,_io); JPDebug("AudioDeviceStart => %d",(int)s); }
    if(s || !_aggregate || !_io) { [self stop]; return fail(err,@"Could not start System Audio Recording. Check Privacy & Security if access was denied",s); }
    _active=YES;
    return YES;
}
- (void)stop {
    atomic_store_explicit(&_rt.wet,false,memory_order_release);
    if(_tap && _desc && _desc.muteBehavior!=CATapUnmuted) [self setMuteBehavior:CATapUnmuted];
    if(_aggregate && _io) { OSStatus a=AudioDeviceStop(_aggregate,_io), b=AudioDeviceDestroyIOProcID(_aggregate,_io); JPDebug("stop aggregate => %d; remove callback => %d",(int)a,(int)b); }
    _io=NULL;
    if(_aggregate) { OSStatus err=AudioHardwareDestroyAggregateDevice(_aggregate); JPDebug("destroy aggregate => %d",(int)err); }
    _aggregate=0;
    if(_tap) { OSStatus err=AudioHardwareDestroyProcessTap(_tap); JPDebug("destroy tap => %d",(int)err); }
    _tap=0; _active=NO; _desc=nil;
}
- (void)dealloc { [self stop]; }
@end
