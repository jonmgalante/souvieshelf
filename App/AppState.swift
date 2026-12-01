import CloudKit
import OSLog
import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    private enum PendingICloudAction {
        case createLibrary
        case acceptShare(CKShare.Metadata)
    }

    @Published private(set) var phase: AppPhase = .launching
    @Published private(set) var activeLibraryContext: ActiveLibraryContext?
    private(set) var shareAcceptanceStartedAt: Date?
    @Published private(set) var offersPastTrips = false
    private static let pendingJoinOfferKey = "pastTrips.awaitingJoinedLibrary"

    func finishDiscoveryOffer() {
        guard let id = activeLibraryContext?.libraryID else { return }
        UserDefaults.standard.set(false, forKey: "pastTrips.offer." + id.uuidString)
        offersPastTrips = false
    }

    @Published var selectedTab: MainTab = .library
    @Published var routePath: [AppRoute] = []
    @Published var isShowingAddSheet = false
    @Published var joinInformation: String?
    @Published var mapFilterContext = MapFilterContext.library(storeScope: .privateLibrary)

    private let dependencies: AppDependencies
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "SouvieShelf",
        category: "AppState"
    )
    private var hasBootstrapped = false
    private var pendingICloudAction: PendingICloudAction?
    private var incomingShareRevision = 0

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        IncomingCloudKitShareCoordinator.shared.register { [weak self] metadata in
            guard let self else { return }
            Task { @MainActor [weak self] in
                await self?.handleIncomingShareMetadata(metadata)
            }
        }
    }

    func launchIfNeeded() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        await refreshLaunchState()
    }

    func createOurLibrary() async {
        joinInformation = nil

        guard await prepareICloudRequiredAction(.createLibrary) else {
            return
        }

        await continueCreatingOurLibrary()
    }

    func showJoinLibraryPlaceholder() {
        joinInformation = "Open your partner's invite link from Messages or Mail on this iPhone. SouvieShelf will join the shared library and reopen here."
    }

    func retryLaunch() async {
        if phase == .waitingForSharedLibrary {
            await refreshWaitingLibrary()
            return
        }
        if (phase == .iCloudUnavailable || phase == .iCloudTemporarilyUnavailable), let pendingICloudAction {
            await retryPendingICloudAction(pendingICloudAction)
            return
        }

        await refreshLaunchState()
    }

    func refreshAfterSharingLifecycleChange() async {
        await refreshLaunchState()
    }

    func applyShareSummary(_ summary: ShareSummary) {
        guard var activeLibraryContext else {
            return
        }

        activeLibraryContext.libraryTitle = summary.libraryName
        activeLibraryContext.partnerState = summary.partnerState
        activeLibraryContext.isOwner = summary.isOwner || activeLibraryContext.storeScope == .privateLibrary
        activeLibraryContext.shareSummary = summary
        self.activeLibraryContext = activeLibraryContext
    }

    func selectTab(_ tab: MainTab) {
        routePath.removeAll()

        if tab == .map {
            let storeScope = activeLibraryContext?.storeScope ?? mapFilterContext.storeScope
            mapFilterContext = .library(storeScope: storeScope)
        }

        selectedTab = tab
    }

    func showMap(filterContext: MapFilterContext) {
        routePath.removeAll()
        mapFilterContext = filterContext
        selectedTab = .map
    }

    func presentAddSheet() {
        isShowingAddSheet = true
    }

    func dismissAddSheet() {
        isShowingAddSheet = false
    }

    func open(_ route: AppRoute) {
        if case .trip = route, let index = routePath.lastIndex(of: route) {
            routePath.removeSubrange((index + 1)...)
            return
        }
        routePath.append(route)
    }

    private func continueCreatingOurLibrary() async {
        do {
            let context = try await dependencies.libraryRepository.createOurLibrary()
            applyReadyState(context, offerDiscovery: true)
        } catch {
            joinInformation = "Couldn't create Our Library yet. Try again."
            phase = .pairing
        }
    }

    private func prepareICloudRequiredAction(_ action: PendingICloudAction) async -> Bool {
        let status = await dependencies.bootstrapRepository.iCloudStatus()
        guard status == .available else {
            logger.info("Blocking an iCloud-required action until the account becomes available again.")
            pendingICloudAction = action
            phase = status == .temporarilyUnavailable ? .iCloudTemporarilyUnavailable : .iCloudUnavailable
            return false
        }

        pendingICloudAction = nil
        return true
    }

    private func retryPendingICloudAction(_ action: PendingICloudAction) async {
        guard await prepareICloudRequiredAction(action) else {
            return
        }

        switch action {
        case .createLibrary:
            await continueCreatingOurLibrary()
        case .acceptShare(let metadata):
            await continueAcceptingIncomingShare(metadata)
        }
    }

    private func refreshLaunchState() async {
        let revision = incomingShareRevision
        let resolution = await dependencies.bootstrapRepository.resolveLaunchContext()
        // Opening an invitation takes precedence over an earlier first-launch lookup.
        guard revision == incomingShareRevision else { return }
        if UserDefaults.standard.bool(forKey: Self.pendingJoinOfferKey) {
            guard case .ready(let context) = resolution, context.storeScope == .sharedLibrary else {
                activeLibraryContext = nil
                phase = .waitingForSharedLibrary
                return
            }
        }
        switch resolution {
        case .needsPairing, .temporarilyUnavailable:
            activeLibraryContext = nil
            phase = resolution == .temporarilyUnavailable ? .iCloudTemporarilyUnavailable : .pairing
        case .ready(let activeLibraryContext):
            applyReadyState(activeLibraryContext)
        }
    }

    private func handleIncomingShareMetadata(_ metadata: CKShare.Metadata) async {
        logger.info(
            "Received CloudKit share metadata for container \(metadata.containerIdentifier, privacy: .public)."
        )

        incomingShareRevision += 1
        hasBootstrapped = true

        guard await prepareICloudRequiredAction(.acceptShare(metadata)) else {
            return
        }

        await continueAcceptingIncomingShare(metadata)
    }

    private func continueAcceptingIncomingShare(_ metadata: CKShare.Metadata) async {
        phase = .launching
        joinInformation = "Joining your shared library..."

        do {
            let startedAt = Date()
            try await dependencies.bootstrapRepository.acceptShare(metadata: metadata)
            await waitForAcceptedLibrary(since: startedAt)
        } catch {
            logger.error("Failed accepting incoming CloudKit share metadata: \(error.localizedDescription, privacy: .public)")
            activeLibraryContext = nil
            joinInformation = error.localizedDescription
            phase = .pairing
        }
    }

    /// Share acceptance can finish before the participant's Library record arrives.
    func waitForAcceptedLibrary(since startedAt: Date = .now) async {
        UserDefaults.standard.set(true, forKey: Self.pendingJoinOfferKey)
        shareAcceptanceStartedAt = startedAt
        activeLibraryContext = nil
        joinInformation = nil
        phase = .waitingForSharedLibrary
        await refreshWaitingLibrary()
    }

    func refreshWaitingLibrary() async {
        guard phase == .waitingForSharedLibrary else { return }
        let resolution = await dependencies.bootstrapRepository.resolveLaunchContext()
        guard phase == .waitingForSharedLibrary, case .ready(let context) = resolution,
              context.storeScope == .sharedLibrary else { return }
        applyReadyState(context, offerDiscovery: true)
    }

    private func applyReadyState(_ context: ActiveLibraryContext, offerDiscovery: Bool = false) {
        let key = "pastTrips.offer." + context.libraryID.uuidString
        let defaults = UserDefaults.standard
        // The accepted share's root can arrive after the app has been terminated.
        let joined = context.storeScope == .sharedLibrary && defaults.bool(forKey: Self.pendingJoinOfferKey)
        if (offerDiscovery || joined) && defaults.object(forKey: key) == nil { defaults.set(true, forKey: key) }
        if joined { defaults.removeObject(forKey: Self.pendingJoinOfferKey) }
        offersPastTrips = defaults.bool(forKey: key)
        pendingICloudAction = nil
        activeLibraryContext = context
        mapFilterContext = .library(storeScope: context.storeScope)
        joinInformation = nil
        selectedTab = .library
        phase = .ready
    }
}
