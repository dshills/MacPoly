import PolyCore
@testable import PolyMCP
import XCTest

final class WeatherToolTests: XCTestCase {
    private func call(_ host: InMemoryMCPDocumentHost, _ settings: [String: JSONValue]) async throws -> (isError: Bool, text: String) {
        let result = await MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()).callTool(name: "weather", arguments: settings)
        guard case .text(let text) = result.content.first else { throw CocoaError(.coderInvalidValue) }
        return (result.isError, text)
    }

    func testOneWordMakesItRain() async throws {
        let host = InMemoryMCPDocumentHost(), before = await host.readSnapshot()
        let reply = try await call(host, ["kind": .string("rain")])
        XCTAssertFalse(reply.isError, reply.text)
        XCTAssertTrue(reply.text.contains("Medium rain with a light wind and wet ground"), reply.text)
        let after = await host.readSnapshot(), rain = try XCTUnwrap(after.environment.weather)
        XCTAssertEqual(rain.kind, .rain)
        XCTAssertGreaterThan(rain.wetness, 0)
        XCTAssertEqual(after.materials, before.materials)
        XCTAssertEqual(after.objects, before.objects)
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.environment, before.environment, "One step takes it back.")
    }

    func testASecondCallChangesTheWeatherAndStopEndsIt() async throws {
        let host = InMemoryMCPDocumentHost(), before = await host.readSnapshot()
        _ = try await call(host, ["kind": .string("rain"), "windDirection": .int(40)])
        _ = try await call(host, ["kind": .string("rain"), "amount": .string("heavy")])
        let state30 = await host.readSnapshot()
        var weather = try XCTUnwrap(state30.environment.weather)
        XCTAssertEqual(weather.amount, 0.9)
        XCTAssertEqual(weather.windDirection, 40, "What a call leaves out stays.")
        XCTAssertEqual(weather.wetness, WeatherSettings.usualWetness(.rain, amount: 0.9), "The ground follows the rain.")
        let storm = try await call(host, ["kind": .string("storm")])
        XCTAssertTrue(storm.text.contains("\"storm\""), storm.text)
        let state36 = await host.readSnapshot()
        weather = try XCTUnwrap(state36.environment.weather)
        XCTAssertTrue(weather.isStorm)
        _ = try await call(host, ["kind": .string("snow"), "wind": .double(3.5)])
        let state39 = await host.readSnapshot()
        weather = try XCTUnwrap(state39.environment.weather)
        XCTAssertEqual(weather, WeatherSettings(kind: .snow, amount: 0.55, windSpeed: 3.5, windDirection: 40, scale: weather.scale))
        XCTAssertEqual(weather.wetness, 0)
        _ = try await call(host, ["kind": .string("stop")])
        let after = await host.readSnapshot()
        XCTAssertEqual(after.environment, before.environment)
        let again = try await call(host, ["kind": .string("stop")])
        XCTAssertFalse(again.isError)
        let same = await host.readSnapshot()
        XCTAssertEqual(same.revision, after.revision, "Nothing to stop is no change.")
    }

    func testWindFollowsTheCamera() async throws {
        let host = InMemoryMCPDocumentHost()
        var heading: [String: Double] = [:]
        for way in ["away", "right", "toward", "left"] {
            _ = try await call(host, ["kind": .string("rain"), "windDirection": .string(way)])
            let state56 = await host.readSnapshot()
            heading[way] = try XCTUnwrap(state56.environment.weather).windDirection
        }
        for (a, b) in [("away", "right"), ("right", "toward"), ("toward", "left")] {
            XCTAssertEqual((heading[b]! - heading[a]! + 360).truncatingRemainder(dividingBy: 360), 90, accuracy: 1e-6)
        }
    }

    func testRefusesWhatDoesNotFit() async throws {
        let host = InMemoryMCPDocumentHost(), before = await host.readSnapshot()
        for bad: [String: JSONValue] in [[:], ["kind": .string("hail")], ["kind": .string("rain"), "amount": .int(2)], ["kind": .string("rain"), "amount": .string("lots")],
                                         ["kind": .string("rain"), "wind": .int(-1)], ["kind": .string("rain"), "windDirection": .string("up")],
                                         ["kind": .string("rain"), "wetGround": .string("yes")], ["kind": .string("rain"), "sceneScale": .int(0)], ["kind": .string("rain"), "color": .int(1)]] {
            let reply = try await call(host, bad)
            XCTAssertTrue(reply.isError, "\(bad)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision)
    }
}
