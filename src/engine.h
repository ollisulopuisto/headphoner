#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#include "peq.h"

void JPSetDebug(bool enabled);
void JPDebug(const char *fmt, ...) __attribute__((format(printf,1,2)));
AudioDeviceID JPDefaultOutput(void);
BOOL JPBuiltinOutput(AudioDeviceID device);
double JPSampleRate(AudioDeviceID device);
NSString *JPJackMode(void);

@interface JPEngine : NSObject
@property(nonatomic, readonly) BOOL active;
@property(nonatomic, readonly) BOOL invalidBuffers;
@property(nonatomic, readonly) unsigned long callbacks;
@property(nonatomic, readonly) unsigned long signalCallbacks;
@property(nonatomic, readonly) BOOL wet;
@property(nonatomic, readonly) unsigned long outputSignalCallbacks;
@property(nonatomic, readonly) NSString *bufferSummary;
- (BOOL)engage:(NSString **)error;
- (BOOL)start:(AudioDeviceID)device profile:(const Profile *)profile error:(NSString **)error;
- (void)stop;
@end
