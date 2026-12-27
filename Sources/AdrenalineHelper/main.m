// Privileged helper, blessed into /Library/PrivilegedHelperTools and run by launchd as root.
//
// Written in Objective-C on purpose: macOS before 10.14.4 ships no Swift runtime, and a
// blessed helper is copied out of the app bundle on its own, so a Swift helper would have
// to load the runtime from the app's Frameworks directory. This file only needs system
// frameworks, so the helper runs on every supported macOS wherever the app lives.
//
// The XPC contract must stay in sync with AdrenalineCore/AdrenalineHelperProtocol.swift:
// the Swift `func enableLidClosePrevention(reply:)` is the selector
// `enableLidClosePreventionWithReply:` here, and the constants below are mirrored from
// `AdrenalineHelperConstants` (checked by AdrenalineHelperConstantsTests).

#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <Security/Security.h>
#import "OwnerWatch.h"

static NSString *const kHelperMachServiceName = @"com.tonioriol.adrenaline.helper";
static NSString *const kAppCodeSigningRequirement = @"anchor apple generic and identifier \"com.tonioriol.adrenaline\" and certificate leaf[subject.OU] = \"B65K228Z97\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists";
static const NSInteger kHelperVersion = 2;
static NSString *const kSleepDisabledKey = @"SleepDisabled";
/// How long prevention outlives an app that crashed or was force quit: long enough for a
/// watchdog to reopen the app without a closed Mac falling asleep in between.
static const NSTimeInterval kAbandonedGrace = 300;
/// Saved while Adrenaline keeps SleepDisabled on. macOS saves that setting too, so after a power
/// cut this tells our leftover from one the user set with `pmset`.
static NSString *const kEngagedKey = @"Engaged";

// Private IOKit power-management SPI (same calls `pmset disablesleep` uses).
extern IOReturn IOPMSetSystemPowerSetting(CFStringRef key, CFTypeRef value);
extern CFDictionaryRef IOPMCopySystemPowerSettings(void);

@protocol AdrenalineHelperProtocol
- (void)enableLidClosePreventionWithReply:(void (^)(NSNumber *success, NSString *_Nullable errorMessage))reply;
- (void)disableLidClosePreventionWithReply:(void (^)(NSNumber *success, NSString *_Nullable errorMessage))reply;
- (void)readLidClosePreventionStatusWithReply:(void (^)(NSNumber *enabled, NSString *_Nullable errorMessage))reply;
- (void)helperVersionWithReply:(void (^)(NSNumber *version))reply;
@end

@interface HelperDelegate : NSObject <NSXPCListenerDelegate, AdrenalineHelperProtocol>
@end

@implementation HelperDelegate {
    OwnerWatch *_ownerWatch;
    BOOL _engaged;
}

- (instancetype)init {
    if ((self = [super init])) {
        __weak typeof(self) weakSelf = self;
        _ownerWatch = [[OwnerWatch alloc] initWithGrace:kAbandonedGrace onAbandoned:^{
            [weakSelf releaseAbandonedPrevention];
        }];
        // Not checked against the setting yet: at boot macOS may restore it after this runs.
        if ([HelperDelegate savedEngaged]) {
            [_ownerWatch awaitOwner];
        }
    }
    return self;
}

- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)connection {
    if (![HelperDelegate clientSatisfiesCodeSigningRequirement:connection]) {
        return NO;
    }

    connection.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(AdrenalineHelperProtocol)];
    connection.exportedObject = self;
    [connection resume];
    return YES;
}

- (void)enableLidClosePreventionWithReply:(void (^)(NSNumber *, NSString *))reply {
    pid_t pid = NSXPCConnection.currentConnection.processIdentifier;
    // On the main queue with the watch, so an expiring grace can't clear a fresh request.
    dispatch_sync(dispatch_get_main_queue(), ^{
        self->_engaged = YES;
        [self->_ownerWatch addOwner:pid];
        [self setLidClosePrevention:YES reply:reply];
    });
}

- (void)disableLidClosePreventionWithReply:(void (^)(NSNumber *, NSString *))reply {
    dispatch_sync(dispatch_get_main_queue(), ^{
        self->_engaged = NO;
        [self->_ownerWatch removeAllOwners];
        [self setLidClosePrevention:NO reply:reply];
    });
}

- (void)readLidClosePreventionStatusWithReply:(void (^)(NSNumber *, NSString *))reply {
    NSNumber *enabled = [HelperDelegate readSleepDisabled];
    if (enabled == nil) {
        reply(@NO, @"Failed to read SleepDisabled");
        return;
    }
    reply(enabled, nil);
}

- (void)helperVersionWithReply:(void (^)(NSNumber *))reply {
    reply(@(kHelperVersion));
}

- (void)setLidClosePrevention:(BOOL)enabled reply:(void (^)(NSNumber *, NSString *))reply {
    if (enabled) {
        [HelperDelegate saveEngaged:YES];
    }
    IOReturn result = IOPMSetSystemPowerSetting((__bridge CFStringRef)kSleepDisabledKey,
                                                enabled ? kCFBooleanTrue : kCFBooleanFalse);
    if (result != kIOReturnSuccess) {
        reply(@NO, [NSString stringWithFormat:@"Failed to update SleepDisabled: IOReturn %d", result]);
        return;
    }
    if (!enabled) {
        [HelperDelegate saveEngaged:NO];
    }

    NSNumber *actual = [HelperDelegate readSleepDisabled];
    if (actual == nil) {
        reply(@NO, @"Failed to read SleepDisabled");
        return;
    }
    reply(@(actual.boolValue == enabled), nil);
}

+ (BOOL)savedEngaged {
    return CFPreferencesGetAppBooleanValue((__bridge CFStringRef)kEngagedKey, (__bridge CFStringRef)kHelperMachServiceName, NULL);
}

+ (void)saveEngaged:(BOOL)engaged {
    CFPreferencesSetAppValue((__bridge CFStringRef)kEngagedKey, engaged ? kCFBooleanTrue : NULL, (__bridge CFStringRef)kHelperMachServiceName);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kHelperMachServiceName);
}

// MARK: - App Ended Without Turning Off

- (void)releaseAbandonedPrevention {
    _engaged = NO;
    NSNumber *disabled = [HelperDelegate readSleepDisabled];
    if (disabled != nil && !disabled.boolValue) {
        // Someone else turned it off: drop the mark, or it would claim a later `pmset` setting.
        [HelperDelegate saveEngaged:NO];
        return;
    }
    [self setLidClosePrevention:NO reply:^(NSNumber *success, NSString *errorMessage) {
        NSLog(@"Adrenaline ended without turning lid-close prevention off; released: %@ %@", success, errorMessage ?: @"");
    }];
    [self sleepIfLidClosedWithAttempts:5];
}

/// macOS only acts on the lid when it moves, so a lid closed earlier needs the sleep it was denied.
/// The kernel applies the cleared setting asynchronously and refuses to sleep until then.
- (void)sleepIfLidClosedWithAttempts:(NSInteger)attempts {
    if (_engaged || attempts == 0 || ![HelperDelegate closedLidShouldSleep]) {
        return;
    }
    io_connect_t connection = IOPMFindPowerManagement(MACH_PORT_NULL);
    IOReturn result = connection == MACH_PORT_NULL ? kIOReturnError : IOPMSleepSystem(connection);
    if (connection != MACH_PORT_NULL) {
        IOServiceClose(connection);
    }
    if (result == kIOReturnSuccess) {
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [self sleepIfLidClosedWithAttempts:attempts - 1];
    });
}

/// False with the lid open, and with an external display on power (closed-lid desktop use).
+ (BOOL)closedLidShouldSleep {
    io_service_t rootDomain = IOServiceGetMatchingService(MACH_PORT_NULL, IOServiceMatching("IOPMrootDomain"));
    if (rootDomain == IO_OBJECT_NULL) {
        return NO;
    }
    id closed = CFBridgingRelease(IORegistryEntryCreateCFProperty(rootDomain, CFSTR("AppleClamshellState"), NULL, 0));
    id causesSleep = CFBridgingRelease(IORegistryEntryCreateCFProperty(rootDomain, CFSTR("AppleClamshellCausesSleep"), NULL, 0));
    IOObjectRelease(rootDomain);
    return [closed isEqual:@YES] && [causesSleep isEqual:@YES];
}

+ (nullable NSNumber *)readSleepDisabled {
    CFDictionaryRef settings = IOPMCopySystemPowerSettings();
    if (settings == NULL) {
        return nil;
    }
    NSDictionary *dictionary = CFBridgingRelease(settings);
    id value = dictionary[kSleepDisabledKey];
    return @([value isKindOfClass:[NSNumber class]] && [value boolValue]);
}

// MARK: - Code Signing Validation

+ (BOOL)clientSatisfiesCodeSigningRequirement:(NSXPCConnection *)connection {
    NSDictionary *attributes = @{ (__bridge NSString *)kSecGuestAttributePid: @(connection.processIdentifier) };
    SecCodeRef code = NULL;
    if (SecCodeCopyGuestWithAttributes(NULL, (__bridge CFDictionaryRef)attributes, kSecCSDefaultFlags, &code) != errSecSuccess
        || code == NULL) {
        return NO;
    }

    SecRequirementRef requirement = NULL;
    if (SecRequirementCreateWithString((__bridge CFStringRef)kAppCodeSigningRequirement, kSecCSDefaultFlags, &requirement) != errSecSuccess
        || requirement == NULL) {
        CFRelease(code);
        return NO;
    }

    OSStatus status = SecCodeCheckValidity(code, kSecCSDefaultFlags, requirement);
    CFRelease(requirement);
    CFRelease(code);
    return status == errSecSuccess;
}

@end

int main(void) {
    @autoreleasepool {
        HelperDelegate *delegate = [[HelperDelegate alloc] init];
        NSXPCListener *listener = [[NSXPCListener alloc] initWithMachServiceName:kHelperMachServiceName];
        listener.delegate = delegate;
        [listener resume];
        [[NSRunLoop currentRunLoop] run];
    }
    return 0;
}
