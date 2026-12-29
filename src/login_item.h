#pragma once
#include <stdbool.h>

// The checkbox is a view of the system status, not a stored preference.
typedef enum { JPLoginOff, JPLoginEnabled, JPLoginNeedsApproval } JPLoginStatus;
typedef enum { JPLoginUnchecked, JPLoginChecked, JPLoginMixed } JPLoginCheckState;
typedef enum { JPLoginRegister, JPLoginUnregister } JPLoginAction;

static inline JPLoginCheckState JPLoginCheckbox(JPLoginStatus status) {
    if(status==JPLoginEnabled) return JPLoginChecked;
    if(status==JPLoginNeedsApproval) return JPLoginMixed;
    return JPLoginUnchecked;
}

static inline JPLoginAction JPLoginActionForStatus(JPLoginStatus status) {
    return status==JPLoginOff?JPLoginRegister:JPLoginUnregister;
}
