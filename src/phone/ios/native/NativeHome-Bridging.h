/* What Swift sees of the C app (swiftc -import-objc-header, tools/ios/build.sh) */
#import <UIKit/UIKit.h>
#include "phone/ios/native/nh_bridge.h"
UIViewController *ios_vc(void);   /* the app's own view controller, SDL's (plat_phone_ios.m) */
