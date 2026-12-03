#import <UIKit/UIKit.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>
#import "AppDelegate.h"

#ifndef BN_AUTOMATION
#define BN_AUTOMATION 0
#endif

static void BNSanitizeStdioDescriptors(void) {
    int fds[2] = { STDOUT_FILENO, STDERR_FILENO };
#if !BN_AUTOMATION
    int devNull = -1;
    for (int i = 0; i < 2; i++) {
        int fd = fds[i];
        struct stat st;
        if (fstat(fd, &st) == 0 && (S_ISFIFO(st.st_mode) || S_ISSOCK(st.st_mode) || isatty(fd))) {
            if (devNull < 0) devNull = open("/dev/null", O_WRONLY);
            if (devNull >= 0) dup2(devNull, fd);
        }
    }
    if (devNull >= 0 && devNull != STDOUT_FILENO && devNull != STDERR_FILENO) {
        close(devNull);
    }
#else
    for (int i = 0; i < 2; i++) {
        int fd = fds[i];
        int flags = fcntl(fd, F_GETFL, 0);
        if (flags >= 0 && !(flags & O_NONBLOCK)) {
            fcntl(fd, F_SETFL, flags | O_NONBLOCK);
        }
    }
#endif
}

int main(int argc, char *argv[]) {
    BNSanitizeStdioDescriptors();
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
