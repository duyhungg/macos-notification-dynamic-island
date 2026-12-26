import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("URLCommandParser Tests")
struct URLCommandParserTests {

    @Test("Parses notify command with hex color and duration")
    func parsesNotifyCommand() throws {
        let url = try #require(URL(string: "dynamicnoti://notify?title=Build%20Passed&subtitle=Tests%20OK&icon=checkmark.circle.fill&color=34C759&duration=4.5"))
        let cmd = URLCommandParser.parse(url)
        #expect(cmd == .notify(
            title: "Build Passed",
            subtitle: "Tests OK",
            symbolName: "checkmark.circle.fill",
            accentColor: IslandColor(hex: "34C759")!,
            duration: 4.5
        ))
    }

    @Test("Parses live activity command with progress and TTL")
    func parsesLiveActivityCommand() throws {
        let url = try #require(URL(string: "dynamicnoti://activity?id=ci-run&title=Deploying&progress=0.65&ttl=120"))
        let cmd = URLCommandParser.parse(url)
        #expect(cmd == .liveActivity(
            id: "ci-run",
            title: "Deploying",
            subtitle: nil,
            progress: 0.65,
            symbolName: "bolt.fill",
            accentColor: .accentPurple,
            ttl: 120
        ))
    }

    @Test("Repeated query keys keep the first value instead of crashing")
    func toleratesDuplicateQueryKeys() throws {
        let url = try #require(URL(string: "dynamicnoti://timer?minutes=5&label=First&Label=Second&minutes=9"))
        #expect(URLCommandParser.parse(url) == .startTimer(seconds: 300, label: "First"))
    }

    @Test("Parses timer, expand, dismiss, and rejects unknown schemes")
    func parsesControlCommands() throws {
        let timerURL = try #require(URL(string: "dynamicnoti://timer?minutes=15&label=Deep%20Work"))
        #expect(URLCommandParser.parse(timerURL) == .startTimer(seconds: 900, label: "Deep Work"))

        let expandURL = try #require(URL(string: "dynamicnoti://expand?tab=shelf"))
        #expect(URLCommandParser.parse(expandURL) == .expand(tab: .shelf))

        let dismissURL = try #require(URL(string: "dynamicnoti://dismiss?id=ci-run"))
        #expect(URLCommandParser.parse(dismissURL) == .dismissActivity(id: "ci-run"))

        let badURL = try #require(URL(string: "https://example.com/notify?title=Test"))
        #expect(URLCommandParser.parse(badURL) == nil)
    }

    @Test("Accepts only a plain bundle identifier as the app to open")
    func notifyApp() throws {
        func app(_ value: String) throws -> String? {
            guard case .notify(_, _, _, _, _, let app)? = URLCommandParser.parse(try #require(URL(string: "notchspace://notify?title=Hi&app=\(value)")))
            else { return "not parsed" }
            return app
        }
        #expect(try app("com.microsoft.VSCode") == "com.microsoft.VSCode")
        #expect(try app("%2FApplications%2FCalculator.app") == nil)
        #expect(try app("Calculator") == nil)
    }
}
