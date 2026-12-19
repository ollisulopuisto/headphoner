#pragma once
#include <stdbool.h>

// The checkbox is a view of the system status, not a stored preference.
typedef enum { JPLoginOff, JPLoginEnabled, JPLoginNeedsApproval, JPLoginUnavailable } JPLoginStatus;
typedef enum { JPLoginUnchecked, JPLoginChecked, JPLoginMixed } JPLoginCheckState;
typedef enum { JPLoginNoAction, JPLoginRegister, JPLoginUnregister } JPLoginAction;

static inline JPLoginCheckState JPLoginCheckbox(JPLoginStatus status) {
    if(status==JPLoginEnabled) return JPLoginChecked;
    if(status==JPLoginNeedsApproval) return JPLoginMixed;
    return JPLoginUnchecked;
}

static inline JPLoginAction JPLoginActionForStatus(JPLoginStatus status) {
    switch(status) {
        case JPLoginOff: return JPLoginRegister;
        case JPLoginEnabled:
        case JPLoginNeedsApproval: return JPLoginUnregister;
        case JPLoginUnavailable: return JPLoginNoAction;
    }
    return JPLoginNoAction;
}
