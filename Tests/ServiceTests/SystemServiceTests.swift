import Testing
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import DBus
import GeoClue2
import Neard
import SensorProxy
import PowerProfiles

/// The system services are exported on a private session bus; the clients take any connection.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DBUS_SESSION_BUS_ADDRESS"] != nil,
                            "Requires a private session bus"))
struct SystemServiceWireTests {
    @Test func geoClue2() async throws {
        try await withServiceConnections { server, client in
            let clientPath = try #require(DBusObjectPath(rawValue: "/org/freedesktop/GeoClue2/Client/1"))
            try await exportFake(on: server, name: "org.freedesktop.GeoClue2",
                                 path: "/org/freedesktop/GeoClue2/Manager",
                                 interface: "org.freedesktop.GeoClue2.Manager",
                                 methods: [try fakeMethod("CreateClient", output: [.objectPath(clientPath)]),
                                           try fakeMethod("GetClient", output: [.string("malformed")])],
                                 properties: [.init(name: "AvailableAccuracyLevel", type: .uint32,
                                                    get: { .uint32(8) })])
            let level = FakePropertyValue(.uint32(0))
            try await exportFake(on: server, name: "org.freedesktop.GeoClue2", path: clientPath.rawValue,
                                 interface: "org.freedesktop.GeoClue2.Client",
                                 methods: [try fakeMethod("Start")],
                                 properties: [level.property("RequestedAccuracyLevel", type: .uint32)])

            let manager = try GeoClue2.Manager(connection: client)
            #expect(try await manager.createClient() == clientPath)
            #expect(try await manager.availableAccuracyLevel == 8)
            await expectMalformedReply { _ = try await manager.getClient() }

            let geoClient = try GeoClue2.Client(connection: client, path: clientPath.rawValue)
            try await geoClient.setRequestedAccuracyLevel(6)
            #expect(try await geoClient.requestedAccuracyLevel == 6)
            #expect(await level.value == .uint32(6))
            try await geoClient.start()
        }
    }

    @Test func neard() async throws {
        try await withServiceConnections { server, client in
            let powered = FakePropertyValue(.boolean(false))
            try await exportFake(on: server, name: "org.neard", path: "/org/neard/nfc0",
                                 interface: "org.neard.Adapter",
                                 methods: [try fakeMethod("StartPollLoop", input: [.string("Dual")]),
                                           try fakeMethod("StopPollLoop", output: [.boolean(true)])],
                                 properties: [powered.property("Powered", type: .boolean),
                                              .init(name: "Mode", type: .string, get: { .string("Idle") })])

            let adapter = try Neard.Adapter(connection: client, path: "/org/neard/nfc0")
            try await adapter.startPollLoop(mode: "Dual")
            #expect(try await adapter.mode == "Idle")
            try await adapter.setPowered(true)
            #expect(try await adapter.powered)
            #expect(await powered.value == .boolean(true))
            await expectMalformedReply { try await adapter.stopPollLoop() }
        }
    }

    @Test func sensorProxy() async throws {
        try await withServiceConnections { server, client in
            try await exportFake(on: server, name: "net.hadess.SensorProxy", path: "/net/hadess/SensorProxy",
                                 interface: "net.hadess.SensorProxy",
                                 methods: [try fakeMethod("ClaimLight"),
                                           try fakeMethod("ReleaseLight", output: [.uint32(1)])],
                                 properties: [.init(name: "LightLevel", type: .double, get: { .double(120.5) })])
            try await exportFake(on: server, name: "net.hadess.SensorProxy", path: "/net/hadess/SensorProxy/Compass",
                                 interface: "net.hadess.SensorProxy.Compass",
                                 methods: [try fakeMethod("ClaimCompass")],
                                 properties: [.init(name: "CompassHeading", type: .double, get: { .double(270) })])

            let sensors = try SensorProxy(connection: client)
            try await sensors.claimLight()
            #expect(try await sensors.lightLevel == 120.5)
            await expectMalformedReply { try await sensors.releaseLight() }

            let compass = try SensorProxy.Compass(connection: client)
            try await compass.claimCompass()
            #expect(try await compass.compassHeading == 270)
        }
    }

    @Test func powerProfiles() async throws {
        try await withServiceConnections { server, client in
            let active = FakePropertyValue(.string("balanced"))
            try await exportFake(on: server, name: "org.freedesktop.UPower.PowerProfiles",
                                 path: "/org/freedesktop/UPower/PowerProfiles",
                                 interface: "org.freedesktop.UPower.PowerProfiles",
                                 methods: [try fakeMethod("HoldProfile",
                                                          input: [.string("performance"), .string("Rendering"),
                                                                  .string("org.example.App")],
                                                          output: [.uint32(7)]),
                                           try fakeMethod("ReleaseProfile", input: [.uint32(7)],
                                                          output: [.string("malformed")])],
                                 properties: [active.property("ActiveProfile", type: .string),
                                              .init(name: "Version", type: .string, get: { .string("0.30") })])

            let profiles = try PowerProfiles(connection: client)
            let cookie = try await profiles.holdProfile(profile: "performance", reason: "Rendering",
                                                        applicationId: "org.example.App")
            #expect(cookie == 7)
            #expect(try await profiles.version == "0.30")
            try await profiles.setActiveProfile("power-saver")
            #expect(try await profiles.activeProfile == "power-saver")
            await expectMalformedReply { try await profiles.releaseProfile(cookie: cookie) }
        }
    }
}
