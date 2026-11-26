//
//  ESCloudKitStatusView.m
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import "ESCloudKitStatusView.h"
#import "ESCloudKitStatusMonitor.h"
#import <QuartzCore/QuartzCore.h>

#pragma mark - ESCloudKitDot (file-private)

@interface ESCloudKitDot : NSView
@property (nonatomic, copy)   NSString *label;
@property (nonatomic, assign) ESCloudKitChannel channel;
@property (nonatomic, assign) ESCloudKitState state;
@property (nonatomic, strong, nullable) NSDate *lastEventDate;
@property (nonatomic, strong, nullable) NSError *lastError;
- (void)applyStatus:(ESCloudKitChannelStatus *)status;
@end

@implementation ESCloudKitDot

- (instancetype)init {
    self = [super initWithFrame:NSMakeRect(0, 0, 8, 8)];
    if (!self) return nil;

    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 4;
    _state = ESCloudKitStateIdle;
    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintEqualToConstant:8],
        [self.heightAnchor constraintEqualToConstant:8],
    ]];
    [self applyAppearance];
    return self;
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

- (void)applyStatus:(ESCloudKitChannelStatus *)status {
    self.lastEventDate = status.date;
    self.lastError = status.error;
    self.state = status.state;
    [self applyAppearance];
    [self refreshTooltip];

    // Burst handling: Import/Export dots fade back to idle ~0.3s after the
    // LAST event in a run. Cancel any pending fade and reschedule. The Link
    // dot holds green — one successful round-trip lights it and it stays lit.
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(fadeToIdle)
                                               object:nil];
    if (status.state == ESCloudKitStateSuccess && self.channel != ESCloudKitChannelLink) {
        [self performSelector:@selector(fadeToIdle) withObject:nil afterDelay:0.3];
    }
}

- (void)fadeToIdle {
    // Only demote a plain Success → Idle. If the dot has since entered Active
    // or Error, leave it alone.
    if (self.state == ESCloudKitStateSuccess) {
        self.state = ESCloudKitStateIdle;
        [self applyAppearance];
    }
}

- (void)applyAppearance {
    [self.layer removeAnimationForKey:@"opacityPulse"];
    self.layer.opacity = 1.0;

    switch (self.state) {
        case ESCloudKitStateIdle:
            self.layer.backgroundColor = NSColor.tertiaryLabelColor.CGColor;
            break;
        case ESCloudKitStateActive:
            self.layer.backgroundColor = NSColor.systemBlueColor.CGColor;
            [self startPulseAnimation];
            break;
        case ESCloudKitStateSuccess:
            self.layer.backgroundColor = NSColor.systemGreenColor.CGColor;
            break;
        case ESCloudKitStateError:
            self.layer.backgroundColor = NSColor.systemRedColor.CGColor;
            break;
    }
}

- (void)startPulseAnimation {
    CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
    pulse.fromValue = @1.0;
    pulse.toValue = @0.35;
    pulse.duration = 0.9;
    pulse.autoreverses = YES;
    pulse.repeatCount = HUGE_VALF;
    [self.layer addAnimation:pulse forKey:@"opacityPulse"];
}

- (NSString *)stateName {
    switch (self.state) {
        case ESCloudKitStateIdle:    return @"Idle";
        case ESCloudKitStateActive:  return @"Active";
        case ESCloudKitStateSuccess: return @"Success";
        case ESCloudKitStateError:   return @"Error";
    }
}

- (void)refreshTooltip {
    NSString *stateStr = [self stateName].lowercaseString;
    if (self.lastEventDate) {
        NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"HH:mm:ss";
        self.toolTip = [NSString stringWithFormat:@"%@ — %@ at %@",
                        self.label, stateStr, [fmt stringFromDate:self.lastEventDate]];
    } else {
        self.toolTip = [NSString stringWithFormat:@"%@ — %@", self.label, stateStr];
    }
}

@end

#pragma mark - ESCloudKitStatusView

@interface ESCloudKitStatusView () <NSPopoverDelegate>
@property (nonatomic, strong) NSArray<ESCloudKitDot *> *dots;
@property (nonatomic, strong, nullable) NSPopover *activePopover;
@end

@implementation ESCloudKitStatusView

- (instancetype)init {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    ESCloudKitDot *link     = [self makeDotWithLabel:@"Setup"  channel:ESCloudKitChannelLink];
    ESCloudKitDot *incoming = [self makeDotWithLabel:@"Import" channel:ESCloudKitChannelImport];
    ESCloudKitDot *outgoing = [self makeDotWithLabel:@"Export" channel:ESCloudKitChannelExport];
    _dots = @[link, incoming, outgoing];

    NSTextField *linkCaption = [self captionLabel:@"Link"];
    NSTextField *inCaption   = [self captionLabel:@"↓ In"];
    NSStackView *row = [NSStackView stackViewWithViews:@[
        link,     linkCaption,
        incoming, inCaption,
        outgoing, [self captionLabel:@"↑ Out"],
    ]];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 4;
    [row setCustomSpacing:10 afterView:linkCaption];
    [row setCustomSpacing:10 afterView:inCaption];

    [self addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.topAnchor constraintEqualToAnchor:self.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
    ]];

    // Start from whatever the monitor has already seen, then follow it.
    ESCloudKitStatusMonitor *monitor = [ESCloudKitStatusMonitor shared];
    for (ESCloudKitDot *dot in _dots) {
        [dot applyStatus:[monitor statusForChannel:dot.channel]];
    }
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(statusChanged:)
                                               name:ESCloudKitStatusDidChangeNotification
                                             object:monitor];
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (ESCloudKitDot *)makeDotWithLabel:(NSString *)label channel:(ESCloudKitChannel)channel {
    ESCloudKitDot *dot = [[ESCloudKitDot alloc] init];
    dot.label = label;
    dot.channel = channel;
    [dot addGestureRecognizer:[[NSClickGestureRecognizer alloc] initWithTarget:self
                                                                        action:@selector(dotClicked:)]];
    return dot;
}

- (NSTextField *)captionLabel:(NSString *)text {
    NSTextField *tf = [NSTextField labelWithString:text];
    tf.translatesAutoresizingMaskIntoConstraints = NO;
    tf.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    tf.textColor = NSColor.secondaryLabelColor;
    return tf;
}

- (void)statusChanged:(NSNotification *)note {
    ESCloudKitChannel channel = [note.userInfo[ESCloudKitStatusChannelKey] integerValue];
    for (ESCloudKitDot *dot in self.dots) {
        if (dot.channel == channel) {
            [dot applyStatus:[[ESCloudKitStatusMonitor shared] statusForChannel:channel]];
        }
    }
}

#pragma mark - Detail popover

- (void)dotClicked:(NSClickGestureRecognizer *)sender {
    if (![sender.view isKindOfClass:[ESCloudKitDot class]]) return;
    ESCloudKitDot *dot = (ESCloudKitDot *)sender.view;
    [self.activePopover performClose:nil];

    NSMutableString *body = [NSMutableString stringWithFormat:@"%@\nState: %@\n",
                             dot.label, [dot stateName]];
    if (dot.lastEventDate) {
        NSISO8601DateFormatter *iso = [[NSISO8601DateFormatter alloc] init];
        [body appendFormat:@"Last event: %@\n", [iso stringFromDate:dot.lastEventDate]];
    }
    if (dot.lastError) {
        [body appendFormat:@"\nError domain: %@\nCode: %ld\n%@",
         dot.lastError.domain,
         (long)dot.lastError.code,
         dot.lastError.localizedDescription ?: @""];
    }

    NSTextField *label = [NSTextField wrappingLabelWithString:body];
    label.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    label.translatesAutoresizingMaskIntoConstraints = NO;

    NSViewController *content = [[NSViewController alloc] init];
    content.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 80)];
    [content.view addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:content.view.topAnchor constant:12],
        [label.bottomAnchor constraintEqualToAnchor:content.view.bottomAnchor constant:-12],
        [label.leadingAnchor constraintEqualToAnchor:content.view.leadingAnchor constant:12],
        [label.trailingAnchor constraintEqualToAnchor:content.view.trailingAnchor constant:-12],
        [content.view.widthAnchor constraintEqualToConstant:400],
    ]];

    NSPopover *popover = [[NSPopover alloc] init];
    popover.behavior = NSPopoverBehaviorTransient;
    popover.contentViewController = content;
    popover.delegate = self;
    self.activePopover = popover;
    [popover showRelativeToRect:dot.bounds ofView:dot preferredEdge:NSRectEdgeMaxY];
}

- (void)popoverDidClose:(NSNotification *)notification {
    if (notification.object == self.activePopover) {
        self.activePopover = nil;
    }
}

@end
