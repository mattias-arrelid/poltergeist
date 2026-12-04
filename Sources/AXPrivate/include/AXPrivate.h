// The private Accessibility function Poltergeist calls. (Its other private
// call, `TCCAccessCheckAuditToken`, is looked up at run time with dlsym, in
// Permission.swift, so that the app still starts if it is gone.)
//
// Declared here, in C, so that Swift imports it with the C calling convention
// and a checked signature, like any other function of the framework.

#ifndef POLTERGEIST_AX_PRIVATE_H
#define POLTERGEIST_AX_PRIVATE_H

#include <ApplicationServices/ApplicationServices.h>

CF_ASSUME_NONNULL_BEGIN

/// The `CGWindowID` of an Accessibility window.
///
/// Private, but long-lived: every window manager (AeroSpace, yabai,
/// Rectangle, AltTab, ...) uses it, because the public API offers no way to
/// get from an Accessibility window to its id.
extern AXError _AXUIElementGetWindow(AXUIElementRef element, CGWindowID *identifier);

CF_ASSUME_NONNULL_END

#endif
