#include "../src/login_item.h"
#include <assert.h>
#include <stdio.h>

static JPLoginStatus click(JPLoginStatus status, bool succeeds, bool needsApproval) {
    JPLoginAction action=JPLoginActionForStatus(status);
    if(!succeeds) return status;
    if(action==JPLoginRegister) return needsApproval?JPLoginNeedsApproval:JPLoginEnabled;
    if(action==JPLoginUnregister) return JPLoginOff;
    return status;
}

int main(void) {
    JPLoginStatus state=JPLoginOff;
    assert(JPLoginCheckbox(state)==JPLoginUnchecked);
    assert(JPLoginActionForStatus(state)==JPLoginRegister);
    state=click(state,true,false);
    assert(JPLoginCheckbox(state)==JPLoginChecked);
    assert(JPLoginActionForStatus(state)==JPLoginUnregister);
    assert(JPLoginCheckbox(click(state,false,false))==JPLoginChecked);
    state=click(state,true,false);
    assert(JPLoginCheckbox(state)==JPLoginUnchecked);
    assert(JPLoginCheckbox(click(state,false,false))==JPLoginUnchecked);
    state=click(state,true,true);
    assert(JPLoginCheckbox(state)==JPLoginMixed);
    assert(JPLoginActionForStatus(state)==JPLoginUnregister);
    assert(JPLoginCheckbox(click(state,true,false))==JPLoginUnchecked);
    assert(JPLoginActionForStatus(JPLoginUnavailable)==JPLoginNoAction);
    assert(JPLoginCheckbox(JPLoginUnavailable)==JPLoginUnchecked);
    puts("PASS: login-item state, toggle direction, approval and unsuccessful changes");
}
