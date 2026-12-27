#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Notices when every app process that turned lid-close prevention on has ended without turning
/// it off (crash, Force Quit), and calls back once nobody has taken over within the grace period.
/// Main queue only.
@interface OwnerWatch : NSObject

- (instancetype)initWithGrace:(NSTimeInterval)grace onAbandoned:(void (^)(void))onAbandoned NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (void)addOwner:(pid_t)pid;
/// Starts the grace period with no owner known: a previous helper left prevention on.
- (void)awaitOwner;
- (void)removeAllOwners;

@end

NS_ASSUME_NONNULL_END
