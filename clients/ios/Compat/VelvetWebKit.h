#import <WebKit/WebKit.h>

// The Swift Result overlay is unavailable on some supported iOS runtimes
// when linked with the 27 SDK. Use WebKit's native no-result API directly.
static inline void VelvetRunScript(WKWebView * _Nonnull view, NSString * _Nonnull script,
                                   WKFrameInfo * _Nonnull frame, WKContentWorld * _Nonnull world) {
    [view evaluateJavaScript:script inFrame:frame inContentWorld:world completionHandler:nil];
}
