//
//  Bridging-Header.h
//  Mini vMac
//

#import "EmulatorCore.h"

// Addresses for the automatic download. Without this private file the app asks for the files instead,
// see README.md.
#if __has_include("PrivateResourceURLs.h")
#include "PrivateResourceURLs.h"
#endif

#ifndef ROMS_URL
#define ROMS_URL ""
#endif
#ifndef SYSTEM_1_URL
#define SYSTEM_1_URL ""
#endif
#ifndef SYSTEM_6_URL
#define SYSTEM_6_URL ""
#endif
