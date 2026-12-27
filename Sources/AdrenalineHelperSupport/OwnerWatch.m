#import "OwnerWatch.h"

@implementation OwnerWatch {
    NSTimeInterval _grace;
    void (^_onAbandoned)(void);
    NSMutableDictionary<NSNumber *, dispatch_source_t> *_owners;
    dispatch_source_t _graceTimer;
}

- (instancetype)initWithGrace:(NSTimeInterval)grace onAbandoned:(void (^)(void))onAbandoned {
    if ((self = [super init])) {
        _grace = grace;
        _onAbandoned = [onAbandoned copy];
        _owners = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)addOwner:(pid_t)pid {
    [self cancelGrace];
    if (_owners[@(pid)] != nil) {
        return;
    }

    // Fires at once when the process has already ended.
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid,
                                                      DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(source, ^{
        [weakSelf ownerEnded:pid];
    });
    _owners[@(pid)] = source;
    dispatch_resume(source);
}

- (void)removeAllOwners {
    [self cancelGrace];
    for (dispatch_source_t source in _owners.allValues) {
        dispatch_source_cancel(source);
    }
    [_owners removeAllObjects];
}

- (void)ownerEnded:(pid_t)pid {
    dispatch_source_t source = _owners[@(pid)];
    if (source == nil) {
        return;
    }
    dispatch_source_cancel(source);
    [_owners removeObjectForKey:@(pid)];
    if (_owners.count == 0) {
        [self awaitOwner];
    }
}

- (void)awaitOwner {
    [self cancelGrace];
    _graceTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(_graceTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(_grace * NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER, 0);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_graceTimer, ^{
        [weakSelf graceEnded];
    });
    dispatch_resume(_graceTimer);
}

- (void)graceEnded {
    if (_graceTimer == nil) {
        return;
    }
    [self cancelGrace];
    _onAbandoned();
}

- (void)cancelGrace {
    if (_graceTimer != nil) {
        dispatch_source_cancel(_graceTimer);
        _graceTimer = nil;
    }
}

@end
