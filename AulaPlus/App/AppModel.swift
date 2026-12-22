import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    enum Phase { case launching, loggedOut, loggedIn }

    private(set) var phase: Phase = .launching
    private(set) var loginNotice: String?

    /// Profile, children, widgets. Cached so the app opens offline.
    let session: Loadable<Session>

    private init() {
        session = Loadable(key: "session") { try await AulaAPI.shared.bootstrap() }
    }

    /// nil = all children.
    var selectedChildId: Int?

    enum Tab: Hashable { case today, messages, calendar, weekPlan, photos, more }
    var selectedTab: Tab = .today
    var messagesPath: [ThreadSummary] = []
    var morePath = NavigationPath()
    var todayPath = NavigationPath()
    var photosPath = NavigationPath()

    /// No week plan in Aula (nurseries, kindergartens): the fourth tab shows photos instead.
    var showsWeekPlan: Bool { session.value?.hasWeekPlan ?? true }

    // MARK: Deep links (notification taps)

    func openThread(id: String) {
        let known = DataStore.shared.threads.value?.first { $0.id == id }
        let thread = known ?? ThreadSummary(id: id, subject: "", preview: "", sender: "", date: nil,
                                            isRead: false, isSensitive: false, regarding: [])
        selectedTab = .messages
        messagesPath = [thread]
    }

    func openPost(id: Int) {
        selectedTab = .more
        Task {
            if let post = try? await AulaAPI.shared.post(id: id) {
                morePath = NavigationPath()
                morePath.append(post)
            }
        }
    }

    func openAlbum(id: Int, title: String) {
        selectedTab = .more
        morePath = NavigationPath()
        morePath.append(Album(id: id, title: title, date: nil, coverURL: nil, count: nil))
    }

    func openNotifications() {
        selectedTab = .more
        morePath = NavigationPath()
        morePath.append(Route.notifications)
    }

    var children: [Child] { session.value?.children ?? [] }

    var visibleChildren: [Child] {
        guard let id = selectedChildId else { return children }
        return children.filter { $0.id == id }
    }

    func child(_ id: Int) -> Child? { children.first { $0.id == id } }

    func start() async {
        if Demo.isOn {
            phase = Demo.screen == "login" ? .loggedOut : .loggedIn
            switch Demo.screen {
            case "messages": selectedTab = .messages
            case "thread": selectedTab = .messages; messagesPath = [Demo.threads[0]]
            case "calendar": selectedTab = .calendar
            case "weekPlan": selectedTab = .weekPlan
            case "more": selectedTab = .more
            case "post": selectedTab = .more; morePath.append(Demo.posts[0])
            case "child": todayPath.append(Demo.noah)
            case "gallery": selectedTab = .more; morePath.append(Route.gallery)
            case "album": selectedTab = .more; morePath.append(Route.gallery); morePath.append(Demo.albums[2])
            case "notifications": selectedTab = .more; morePath.append(Route.notifications)
            case "settings": selectedTab = .more; morePath.append(Route.settings)
            case "empty": selectedTab = .more; morePath.append(Route.empty)
            case "tasks", "presence":
                let r: Route = Demo.screen == "tasks" ? .tasks : .presence
                Task { try? await Task.sleep(for: .milliseconds(700)); todayPath.append(r) }
            case "event": selectedTab = .calendar
            case "createEvent": selectedTab = .calendar
            case "compose": selectedTab = .messages
            case "createAlbum": selectedTab = .more; morePath.append(Route.gallery)
            case "profile", "birthdays", "menu", "contacts", "groups", "search", "consents", "importantDates", "documents", "posts", "vacations":
                selectedTab = .more
                let r: Route = switch Demo.screen {
                case "profile": .profile
                case "birthdays": .birthdays
                case "menu": .menu
                case "contacts": .contacts
                case "groups": .groups
                case "search": .search
                case "consents": .consents
                case "importantDates": .importantDates
                case "documents": .documents
                case "vacations": .vacations
                default: .posts
                }
                morePath.append(r)
            default: break
            }
            AppLock.shared.sync(loggedIn: false)
            if Demo.screen == "lock" { AppLock.shared.showLockedForDemo() }
            if session.value == nil { await session.refresh() }   // demo picked on the login screen
            return
        }
        let hasTokens = await TokenStore.shared.hasTokens
        phase = hasTokens ? .loggedIn : .loggedOut
        AppLock.shared.sync(loggedIn: hasTokens)
        if hasTokens { await session.load() }
    }

    func didLogin() async {
        loginNotice = nil
        await AulaAPI.shared.reset()
        phase = .loggedIn
        AppLock.shared.sync(loggedIn: true)
        AppLock.shared.offerAfterLogin()
        await session.refresh()
    }

    func sessionExpired() {
        guard phase == .loggedIn else { return }
        loginNotice = String(localized: "Din Aula-session er udløbet. Log ind med MitID igen.")
        phase = .loggedOut
        AppLock.shared.sync(loggedIn: false)
    }

    func logout() async {
        let wasDemo = Demo.isOn
        ParentTaskFinder.shared.didLogOut(wasDemo: wasDemo)   // before leaving the demo, so the right file is cleared
        MenuStore.shared.didLogOut()
        Demo.leave()
        ParentTaskFinder.shared.reload()
        MenuStore.shared.load()
        await TokenStore.shared.clear()
        await AulaAPI.shared.reset()
        DiskCache.clear()
        AulaAPI.clearDownloads()
        DataStore.shared.reset()
        session.forget()
        WidgetSnapshot(children: [], unread: 0, latestSender: nil, latestSubject: nil, updated: .now).save()
        BackgroundRefresh.updateBadge(0, force: true)
        selectedChildId = nil
        phase = .loggedOut
        AppLock.shared.sync(loggedIn: false)
    }
}
