#include <os/log.h>

#include <DriverKit/DriverKit.h>
#include <HIDDriverKit/HIDDriverKit.h>

#include "MamerGunHIDSwallow.h"

struct MamerGunHIDSwallow_IVars
{
};

bool MamerGunHIDSwallow::init()
{
    if (!super::init()) {
        return false;
    }
    ivars = IONewZero(MamerGunHIDSwallow_IVars, 1);
    if (ivars == nullptr) {
        return false;
    }
    return true;
}

void MamerGunHIDSwallow::free()
{
    IOSafeDeleteNULL(ivars, MamerGunHIDSwallow_IVars, 1);
    super::free();
}

kern_return_t
IMPL(MamerGunHIDSwallow, Start)
{
    kern_return_t ret = super::Start(provider, SUPERDISPATCH);
    if (ret != kIOReturnSuccess) {
        return ret;
    }
    os_log(OS_LOG_DEFAULT, "MamerGunHID: swallowing virtual device events");
    return kIOReturnSuccess;
}

kern_return_t
IMPL(MamerGunHIDSwallow, Stop)
{
    return super::Stop(provider, SUPERDISPATCH);
}

// Deliberately empty: never call the base implementation, so no event
// from the virtual devices ever reaches the system event stream.
void MamerGunHIDSwallow::handleReport(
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
