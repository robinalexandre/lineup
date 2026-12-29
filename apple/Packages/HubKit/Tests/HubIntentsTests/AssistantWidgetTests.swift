import Foundation
import HubAPI
import HubCore
import Testing

@testable import HubIntents

/// The assistant widget: whose name it shows, and what the chat does once a button opened it.
@Suite("Assistant widget")
struct AssistantWidgetTests {
    private static let now = Date(timeIntervalSince1970: 1_795_000_000)

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "assistant-widget-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    @Test("The name set on the hub, its initial on the badge", arguments: [("Alma", "A"), ("élio", "É")])
    func showsTheName(name: String, initial: String) {
        let model = WidgetLoader(runtime: .demo()).assistant(name: name)
        #expect(model.availability == .ready)
        #expect(model.heading == name && model.spokenName == name && model.initial == initial)
    }

    @Test("No name read yet: the app's own word, and no letter")
    func withoutAName() {
        let model = WidgetLoader(runtime: .demo()).assistant(name: nil)
        #expect(model.heading == HubAbout.defaultAssistantName)
        #expect(model.spokenName == "l’assistant" && model.initial == nil)
    }

    @Test("Unpaired, it says so and names nobody")
    func unpaired() {
        let runtime = IntentRuntime.demo(MockOptions(scenario: .unpaired))
        #expect(WidgetLoader(runtime: runtime).assistant(name: "Alma") == AssistantWidgetModel(availability: .unpaired))
    }

    @Test("A request is kept until the chat clears it")
    func keptUntilCleared() throws {
        try withDefaults { defaults in
            #expect(ChatRequest.pending(at: Self.now, in: defaults) == nil)
            ChatRequest.post(.voice, at: Self.now, in: defaults)
            #expect(ChatRequest.pending(at: Self.now, in: defaults) == .voice)
            #expect(ChatRequest.pending(at: Self.now.addingTimeInterval(5), in: defaults) == .voice)
            ChatRequest.clear(in: defaults)
            #expect(ChatRequest.pending(at: Self.now, in: defaults) == nil)
        }
    }

    @Test("The last button tapped wins")
    func lastWins() throws {
        try withDefaults { defaults in
            ChatRequest.post(.voice, at: Self.now, in: defaults)
            ChatRequest.post(.question, at: Self.now.addingTimeInterval(1), in: defaults)
            #expect(ChatRequest.pending(at: Self.now.addingTimeInterval(2), in: defaults) == .question)
        }
    }

    @Test("A request older than 30 s, or from the future, never opens the microphone")
    func stale() throws {
        try withDefaults { defaults in
            ChatRequest.post(.voice, at: Self.now, in: defaults)
            #expect(ChatRequest.pending(at: Self.now.addingTimeInterval(30), in: defaults) == nil)
            #expect(ChatRequest.pending(at: Self.now.addingTimeInterval(-1), in: defaults) == nil)
        }
    }

    @Test("A question never waits; a voice message waits for the hub to say it understands them")
    func answers() {
        for hears in [nil, true, false] as [Bool?] {
            #expect(ChatRequest.question.answer(hearsVoice: hears) == .write)
        }
        #expect(ChatRequest.voice.answer(hearsVoice: nil) == .wait)
        #expect(ChatRequest.voice.answer(hearsVoice: true) == .record)
        #expect(ChatRequest.voice.answer(hearsVoice: false) == .voiceUnavailable)
    }
}
