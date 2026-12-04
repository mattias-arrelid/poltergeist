import ApplicationServices
import PoltergeistCore
import Testing

@testable import Poltergeist

@Suite struct AccessibilityFailureTests {
  @Test func onlyARefusalByMacOSMeansNoPermission() {
    #expect(AccessibilityFailure(AXError.success) == nil)
    #expect(AccessibilityFailure(AXError.apiDisabled) == .notPermitted)
    #expect(AccessibilityFailure(AXError.cannotComplete) == .noAnswer)
    #expect(AccessibilityFailure(AXError.invalidUIElement) == .gone)
  }

  @Test func everyKindOfUnsupportedReadsTheSame() {
    for error in [
      AXError.attributeUnsupported, .actionUnsupported, .notImplemented,
      .parameterizedAttributeUnsupported,
    ] {
      #expect(AccessibilityFailure(error) == .unsupported)
    }
  }

  @Test func anErrorWithoutAKindOfItsOwnKeepsItsValue() {
    #expect(AccessibilityFailure(AXError.failure) == .other(AXError.failure.rawValue))
  }
}
