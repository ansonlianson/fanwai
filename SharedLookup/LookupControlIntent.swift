import AppIntents
import Foundation

enum LookupOpenDestination: String, AppEnum {
    case currentSong
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "入口"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.currentSong: "查这首歌"]
}

struct OpenLookupIntent: OpenIntent {
    static let title: LocalizedStringResource = "查这首歌"
    static let supportedModes: IntentModes = .foreground(.immediate)
    static let allowedExecutionTargets: IntentExecutionTargets = [.main]
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "入口", default: .currentSong) var target: LookupOpenDestination

    @MainActor
    func perform() async throws -> IntentResultContainer<Never, Never, Never, Never> {
        #if !FANWAI_WIDGET_EXTENSION
        await LookupCoordinator.shared.openAndLookup(in: LookupRuntime.shared.library)
        return .result()
        #else
        throw LookupExtensionError.mainProcessRequired
        #endif
    }
}

struct CancelLookupIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "停止查找"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .background
    static let allowedExecutionTargets: IntentExecutionTargets = [.main]
    @Parameter(title: "任务") var taskID: String
    init() {}
    init(taskID: String) { self.taskID = taskID }
    @MainActor func perform() async throws -> IntentResultContainer<Never, Never, Never, Never> {
        #if !FANWAI_WIDGET_EXTENSION
        if let id = UUID(uuidString: taskID) { LookupCoordinator.shared.cancel(id) }
        return .result()
        #else
        throw LookupExtensionError.mainProcessRequired
        #endif
    }
}

private enum LookupExtensionError: Error { case mainProcessRequired }
