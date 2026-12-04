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
      #expect(AccessibilityFailure(error) == .unsupported(error.rawValue))
      #expect(AccessibilityFailure(error)?.reason == "it does not support this")
    }
  }

  /// The log names the code behind the reason, so that two kinds of
  /// "unsupported" can be told apart, and an unknown one looked up.
  @Test func theLogNamesTheErrorAndItsNumber() {
    let noAnswer = AXError.cannotComplete
    #expect(
      AccessibilityFailure(noAnswer)?.logReason
        == "it did not answer in time (AXError.cannotComplete, \(noAnswer.rawValue))")
    let notImplemented = AXError.notImplemented
    #expect(
      AccessibilityFailure(notImplemented)?.logReason
        == "it does not support this (AXError.notImplemented, \(notImplemented.rawValue))")
    #expect(
      AccessibilityFailure(AXError.failure)?.logReason
        == "of an Accessibility error (AXError.failure, \(AXError.failure.rawValue))")
  }

  /// Every failure made from an `AXError` names it back.
  @Test func everyFailureFromAnErrorNamesThatError() {
    for error in [
      AXError.apiDisabled, .cannotComplete, .invalidUIElement, .illegalArgument, .noValue,
      .attributeUnsupported, .failure, .notEnoughPrecision,
    ] {
      #expect(AccessibilityFailure(error)?.error == error)
    }
  }

  /// Nothing was asked, so no code: naming one would claim a call.
  @Test func notAskingNamesNoError() {
    #expect(AccessibilityFailure.withoutPermission.error == nil)
    #expect(
      AccessibilityFailure.withoutPermission.logReason
        == "Poltergeist does not have the permission")
  }

  @Test func anErrorWithoutAKindOfItsOwnKeepsItsValue() {
    #expect(AccessibilityFailure(AXError.failure) == .other(AXError.failure.rawValue))
  }
}
