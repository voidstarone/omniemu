#include <os/log.h>

#include <DriverKit/DriverKit.h>
#include <HIDDriverKit/HIDDriverKit.h>

#include "OmniEmuGunHIDSwallow.h"

struct OmniEmuGunHIDSwallow_IVars
{
};

bool OmniEmuGunHIDSwallow::init()
{
    if (!super::init()) {
        return false;
    }
    ivars = IONewZero(OmniEmuGunHIDSwallow_IVars, 1);
    if (ivars == nullptr) {
        return false;
    }
    return true;
}

void OmniEmuGunHIDSwallow::free()
{
    IOSafeDeleteNULL(ivars, OmniEmuGunHIDSwallow_IVars, 1);
    super::free();
}

kern_return_t
IMPL(OmniEmuGunHIDSwallow, Start)
{
    kern_return_t ret = super::Start(provider, SUPERDISPATCH);
    if (ret != kIOReturnSuccess) {
        return ret;
    }
    os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: swallowing virtual device events");
    return kIOReturnSuccess;
}

kern_return_t
IMPL(OmniEmuGunHIDSwallow, Stop)
{
    return super::Stop(provider, SUPERDISPATCH);
}

// Deliberately empty: never call the base implementation, so no event
// from the virtual devices ever reaches the system event stream.
void OmniEmuGunHIDSwallow::handleReport(
    uint64_t timestamp,
    uint8_t * report,
    uint32_t reportLength,
    IOHIDReportType reportType,
    uint32_t reportID)
{
    (void)timestamp;
    (void)report;
    (void)reportLength;
    (void)reportType;
    (void)reportID;
}
