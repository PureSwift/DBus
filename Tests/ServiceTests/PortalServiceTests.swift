import Testing
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import DBus
import FreedesktopPortal

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DBUS_SESSION_BUS_ADDRESS"] != nil,
                            "Requires a private session bus"))
struct PortalServiceWireTests {
    @Test func networkAndPowerMonitors() async throws {
        try await withServiceConnections { server, client in
            let desktop = DBusExportedObject([
                DBusInterfaceImplementation(
                    name: try #require(DBusInterface(rawValue: "org.freedesktop.portal.NetworkMonitor")),
                    methods: [try fakeMethod("CanReach", input: [.string("example.org"), .uint32(443)],
                                             output: [.boolean(true)]),
                              try fakeMethod("GetConnectivity", output: [.string("malformed")])],
                    properties: [.init(name: "version", type: .uint32, get: { .uint32(3) })]),
                DBusInterfaceImplementation(
                    name: try #require(DBusInterface(rawValue: "org.freedesktop.portal.PowerProfileMonitor")),
                    properties: [.init(name: "power-saver-enabled", type: .boolean, get: { .boolean(true) })])
            ])
            await server.export(desktop, at: try #require(DBusObjectPath(rawValue: "/org/freedesktop/portal/desktop")))
            _ = try await server.requestName(try #require(DBusBusName(rawValue: "org.freedesktop.portal.Desktop")))

            let network = try FreedesktopPortal.NetworkMonitor(connection: client)
            #expect(try await network.canReach(hostname: "example.org", port: 443))
            #expect(try await network.version == 3)
            await expectMalformedReply { _ = try await network.getConnectivity() }

            let power = try FreedesktopPortal.PowerProfileMonitor(connection: client)
            #expect(try await power.powerSaverEnabled)
        }
    }

    @Test func documents() async throws {
        try await withServiceConnections { server, client in
            let filename = DBusMessageArgument.byteArray(Array("/home/user/notes.txt\0".utf8))
            guard case .array(let bytes) = filename else {
                throw DBusProtocolError.invalidValue("Expected a byte array")
            }
            try await exportFake(on: server, name: "org.freedesktop.portal.Documents",
                                 path: "/org/freedesktop/portal/documents",
                                 interface: "org.freedesktop.portal.Documents",
                                 methods: [try fakeMethod("Lookup", input: [filename], output: [.string("a1b2c3")]),
                                           try fakeMethod("Delete", input: [.string("a1b2c3")],
                                                          output: [.boolean(false)])],
                                 properties: [.init(name: "version", type: .uint32, get: { .uint32(5) })])

            let documents = try FreedesktopPortal.Documents(connection: client)
            #expect(try await documents.lookup(filename: bytes) == "a1b2c3")
            #expect(try await documents.version == 5)
            await expectMalformedReply { try await documents.delete(docId: "a1b2c3") }
        }
    }

    @Test func location() async throws {
        try await withServiceConnections { server, client in
            let session = try #require(DBusObjectPath(rawValue: "/org/freedesktop/portal/desktop/session/1_42/t"))
            let options = try #require(DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, []))
            try await exportFake(on: server, name: "org.freedesktop.portal.Desktop",
                                 path: "/org/freedesktop/portal/desktop",
                                 interface: "org.freedesktop.portal.Location",
                                 methods: [try fakeMethod("CreateSession", input: [.dictionary(options)],
                                                          output: [.objectPath(session)])],
                                 properties: [.init(name: "version", type: .uint32, get: { .uint32(1) })])

            let location = try FreedesktopPortal.Location(connection: client)
            #expect(try await location.createSession(options: options) == session)
            #expect(try await location.version == 1)
        }
    }
}
