#if os(iOS)
import Foundation
import Testing
@testable import CmuxMobileWorkspaces

/// A Mac file's card on the phone says the reason it failed, names the Mac once, and offers the
/// action that helps (Aziz's proof.html card, 2026-12-19: the Mac named three times, "isn't on the
/// Mac anymore" beside "the mirrored page can show it").
@MainActor
struct NativeBrowserProblemCopyTests {
    let mac = "Aziz's MacBook Pro (NIGHTLY)"
    let file = URL(string: "file:///Users/aziz/Desktop/proof.html")!

    func copy(_ failure: MacFileFailure, canMirror: Bool = true) -> NativeBrowserProblemCopy {
        let problem = BrowserTabModel.Problem(url: file, isMacOnly: true, isPrivateNetwork: false, message: "", macFile: failure)
        return NativeBrowserProblemCopy(problem, macName: mac, canMirror: canMirror)
    }

    nonisolated static let all: [MacFileFailure] = [.missing, .unreadable, .offline, .macOutdated, .stalled, .notText, .other("")]

    @Test(arguments: all)
    func namesTheMacOnceAndNeverContradictsItself(_ failure: MacFileFailure) {
        let card = copy(failure)
        let text = card.title + " " + card.message
        #expect(text.components(separatedBy: mac).count - 1 <= 1, "\(failure): \(text)")
        #expect(!text.contains("mirrored page can show"), "\(failure): \(text)")
        // The card reads the file again by itself: it never asks the person to.
        #expect(card.primary != .retry && card.secondary != .retry, "\(failure): no Try Again")
        #expect(!text.lowercased().contains("try again"), "\(failure): \(text)")
    }

    @Test func eachReasonHasItsOwnTitle() {
        let titles = Self.all.map { copy($0).title }
        #expect(Set(titles).count == titles.count, "\(titles)")
    }

    @Test func aFileTheMacCantReadIsNotCalledGone() {
        let card = copy(.unreadable)
        #expect(!card.message.contains("anymore") && !card.title.contains("not found"))
        #expect(card.message.contains("permission"))
        #expect(card.primary == .mirror && card.secondary == nil, "the Mac's own browser can read it")
    }

    @Test func aMissingFileSaysItOpensWhenItComesBack() {
        let card = copy(.missing)
        #expect(card.title == "File not found")
        #expect(card.message.hasSuffix("It opens here if it comes back."))
        #expect(card.primary == .mirror && card.secondary == nil)
    }

    @Test func offlineOffersNoMirror() {
        let card = copy(.offline, canMirror: false)
        #expect(card.primary == nil && card.secondary == nil)
        #expect(card.message == "Wake \(mac) and open cmux. proof.html opens here when it's back.")
    }

    @Test func withoutALinkTheOtherActionTakesTheCapsule() {
        #expect(copy(.unreadable, canMirror: false).primary == nil)
        #expect(copy(.notText, canMirror: false).primary == nil)
        // A page of the web keeps its Try Again (the person starts the server, the network comes back).
        let web = BrowserTabModel.Problem(url: URL(string: "https://example.com")!, isMacOnly: false, isPrivateNetwork: false, message: "x")
        #expect(NativeBrowserProblemCopy(web, macName: mac, canMirror: false).primary == .retry)
    }

    @Test func theMacsOwnSentenceShowsForAnyOtherFailure() {
        #expect(copy(.other("The file changed while downloading. Try again.")).message == "The file changed while downloading. Try again.")
        #expect(copy(.other("")).message == "Something went wrong reading proof.html from \(mac).")
    }

    @Test func loadingSaysWhereItComesFromAndOffersMirrorAsText() {
        let card = NativeBrowserProblemCopy.loading(file: file, macName: mac, canMirror: true)
        #expect(card.title == "Opening proof.html" && card.message == "From \(mac)")
        #expect(card.primary == nil && card.secondary == .mirror)
    }

    @Test func theCardsOwnRetryBacksOffToAMinute() {
        let first = NativeBrowserPage.autoRetryDelay(after: 1), later = NativeBrowserPage.autoRetryDelay(after: 30)
        #expect(first >= .milliseconds(1600) && first <= .milliseconds(2400))
        #expect(later >= .seconds(48) && later <= .seconds(72))
    }

    /// The card's retry keeps the card up while it reads (no blank page between tries) and counts
    /// the failures it backs off by; a read that works clears the card.
    @Test func aQuietRetryKeepsTheCardUntilTheReadAnswers() async {
        let model = BrowserTabModel(url: nil, guardsMacAddresses: true)
        var fails = true
        model.readMacHTML = { _ in
            try await Task.sleep(for: .milliseconds(20))
            if fails { throw MacFileReadError(.offline) }
            return "<p>proof</p>"
        }
        model.load(file)
        for _ in 0..<400 where model.problem == nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.macFileFailures == 1)
        model.mirrorFailed = true
        model.retryMacFile()
        #expect(model.problem?.macFile == .offline && model.readingMacFile == nil, "the card stays up while it reads")
        for _ in 0..<400 where model.macFileFailures < 2 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.macFileFailures == 2)
        #expect(model.mirrorFailed, "the card's own retry keeps what the person's Mirror tap said")
        fails = false
        model.retryMacFile()
        for _ in 0..<400 where model.problem != nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.problem == nil && model.macFileFailures == 0 && !model.mirrorFailed)
    }

    @Test func errorsClassify() {
        #expect(MacFileFailure(MacFileReadError(.missing)) == .missing)
        #expect(MacFileFailure(MacHTMLUnavailable()) == .offline)
        #expect(MacFileFailure(CancellationError()) == .offline, "the link went away during the read")
        struct Said: LocalizedError { var errorDescription: String? { "Nope." } }
        #expect(MacFileFailure(Said()) == .other("Nope."))
    }

    /// The tab's model keeps the reader's reason (not a sentence) for its card, and says it is
    /// reading while the Mac's file is on its way.
    @Test func theModelKeepsTheReasonAndTheReadingState() async {
        let model = BrowserTabModel(url: nil, guardsMacAddresses: true)
        model.readMacHTML = { _ in
            try await Task.sleep(for: .milliseconds(20))
            throw MacFileReadError(.unreadable, message: "cmux on this Mac can't read this file")
        }
        model.load(file)
        #expect(model.readingMacFile == file, "reading at once, before the Mac answers")
        for _ in 0..<400 where model.problem == nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.problem?.macFile == .unreadable)
        #expect(model.readingMacFile == nil)
    }
}

extension MacFileFailure: CustomTestStringConvertible {
    public var testDescription: String { "\(self)" }
}
#endif
