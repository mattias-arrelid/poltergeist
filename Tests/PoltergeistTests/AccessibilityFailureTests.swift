import ApplicationServices
import PoltergeistCore
import Testing

@testable import Poltergeist

/// Core spells the `AXError` codes out as numbers; these are the real ones.
@Suite struct AccessibilityFailureTests {
  @Test func theNumbersInCoreAreTheSystemsOwn() {
    #expect(AccessibilityFailure(AXError.success) == nil)
    #expect(AccessibilityFailure(AXError.apiDisabled) == .notPermitted)
    #expect(AccessibilityFailure(AXError.cannotComplete) == .noAnswer)
    #expect(AccessibilityFailure(AXError.invalidUIElement) == .gone)
    #expect(AccessibilityFailure(AXError.illegalArgument) == .refused)
    #expect(AccessibilityFailure(AXError.noValue) == .noValue)
    for error in [
      AXError.attributeUnsupported, .actionUnsupported, .notImplemented,
      .parameterizedAttributeUnsupported,
    ] {
      #expect(AccessibilityFailure(error) == .unsupported)
    }
  }
}
