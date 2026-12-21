import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// One animal's recordings and where their training stands (hub-api.md §40, feature
/// `animal_translation`, under test). The sounds themselves are never kept on the device.
@MainActor
@Observable
final class AnimalTranslationStore {
    @ObservationIgnored let repository: Repository

    private(set) var page: AnimalTranslationPage?
    private(set) var error: APIError?

    init(repository: Repository) {
        self.repository = repository
    }

    func refresh() async {
        do throws(APIError) {
            page = try await repository.client.send(Routes.AnimalTranslation.page())
            error = nil
        } catch {
            guard error != .cancelled else { return }
            if error == .notFound { page = nil }
            self.error = error
        }
    }

    func rename(_ name: String?) async throws(APIError) {
        page = try await repository.client.send(Routes.AnimalTranslation.name(name))
    }

    /// Takes the endpoint rather than the sound: a retry sends the same one, key included.
    func add(_ request: Endpoint<AnimalRecordingResponse>) async throws(APIError) {
        let added = try await repository.client.send(request)
        page?.training = added.training
        page?.recordings.removeAll { $0.id == added.recording.id }
        page?.recordings.insert(added.recording, at: 0)
    }

    func relabel(_ recording: AnimalRecording, context: String) async throws(APIError) {
        let changed = try await repository.client.send(Routes.AnimalTranslation.relabel(recording.id, context: context))
        page?.training = changed.training
        if let index = page?.recordings.firstIndex(where: { $0.id == recording.id }) { page?.recordings[index] = changed.recording }
    }

    func delete(_ recording: AnimalRecording) async throws(APIError) {
        do throws(APIError) {
            _ = try await repository.client.send(Routes.AnimalTranslation.delete(recording.id))
        } catch {
            // Already gone, from another device.
            guard error == .notFound else { throw error }
        }
        page?.recordings.removeAll { $0.id == recording.id }
        await refresh()
    }

    func audio(of recording: AnimalRecording) async throws(APIError) -> Data {
        try await repository.client.send(Routes.AnimalTranslation.audio(recording.id))
    }

    func interpret(_ sound: AnimalSound) async throws(APIError) -> AnimalGuess {
        try await repository.client.send(Routes.AnimalTranslation.interpret(sound)).guess
    }
}
