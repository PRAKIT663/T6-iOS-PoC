// plume's plume_apple.mm for UIKit: the original needs AppKit and IOKit, which iOS does not have. Same interface
// (plume_apple.h), so plume_metal.cpp is compiled as it is. plume: MIT, Copyright (c) 2024 renderbag and contributors.
#include "plume_apple.h"

#import <UIKit/UIKit.h>

namespace plume {
// Metal on iOS always runs on Apple's GPU.
RenderDeviceVendor getRenderDeviceVendor(uint64_t) { return RenderDeviceVendor::APPLE; }

// The "window" is the UIView that holds the CAMetalLayer.
CocoaWindow::CocoaWindow(void* window) : windowHandle(window), cachedAttributes{0, 0, 0, 0}, cachedRefreshRate(0) {
    if (window == nullptr) return;
    updateWindowAttributesInternal(true);
    updateRefreshRateInternal(true);
}

CocoaWindow::~CocoaWindow() {}

static void onMain(bool sync, dispatch_block_t block) {
    if ([NSThread isMainThread]) block();
    else if (sync) dispatch_sync(dispatch_get_main_queue(), block);
    else dispatch_async(dispatch_get_main_queue(), block);
}

void CocoaWindow::updateWindowAttributesInternal(bool forceSync) {
    onMain(forceSync, ^{
        UIView* view = (__bridge UIView*)windowHandle;
        const CGRect b = view.bounds;
        const CGFloat s = view.contentScaleFactor;
        std::lock_guard<std::mutex> lock(attributesMutex);
        cachedAttributes = {0, 0, (int)round(b.size.width * s), (int)round(b.size.height * s)};
    });
}

void CocoaWindow::updateRefreshRateInternal(bool forceSync) {
    onMain(forceSync, ^{ cachedRefreshRate.store((int)UIScreen.mainScreen.maximumFramesPerSecond); });
}

void CocoaWindow::getWindowAttributes(CocoaWindowAttributes* attributes) const {
    const_cast<CocoaWindow*>(this)->updateWindowAttributesInternal(false);
    std::lock_guard<std::mutex> lock(attributesMutex);
    *attributes = cachedAttributes;
}

int CocoaWindow::getRefreshRate() const { return cachedRefreshRate.load(); }
void CocoaWindow::toggleFullscreen() {}
}  // namespace plume
