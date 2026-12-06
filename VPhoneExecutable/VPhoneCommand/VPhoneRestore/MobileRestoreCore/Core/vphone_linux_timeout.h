/* TCG emulation timeout scaling for QEMU vresearch101 + vusb-muxd. */
#ifndef VPHONE_LINUX_TIMEOUT_H
#define VPHONE_LINUX_TIMEOUT_H
#include <stdlib.h>
#include <unistd.h>

static inline unsigned int vphone_linux_timeout(unsigned int ms)
{
    const char *env = getenv("VPHONE_RESTORE_TIMEOUT_SCALE");
    int scale = 1;
    if (env && *env) {
        scale = atoi(env);
    } else if (getenv("VPHONE_VUSB_SOCK") != NULL || access("/tmp/vphone-active-vusb.json", F_OK) == 0) {
        scale = 10;
    }
    return ms * (unsigned int)(scale > 0 ? scale : 1);
}
#endif
