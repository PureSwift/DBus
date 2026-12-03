import Testing
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import DBus
import EvolutionDataServer

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DBUS_SESSION_BUS_ADDRESS"] != nil,
                            "Requires a private session bus"))
struct EvolutionDataServerWireTests {
    @Test func addressBook() async throws {
        try await withServiceConnections { server, client in
            let bookPath = "/org/gnome/evolution/dataserver/Subprocess/Backend/AddressBook/1/2"
            let backend = "org.gnome.evolution.dataserver.AddressBook10.Backend1"
            let vcard = "BEGIN:VCARD\r\nVERSION:3.0\r\nUID:contact-1\r\nFN:Ada Lovelace\r\nEND:VCARD"
            try await exportFake(on: server, name: "org.gnome.evolution.dataserver.AddressBook10",
                                 path: "/org/gnome/evolution/dataserver/AddressBookFactory",
                                 interface: "org.gnome.evolution.dataserver.AddressBookFactory",
                                 methods: [try fakeMethod("OpenAddressBook", input: [.string("system-address-book")],
                                                          output: [.string(bookPath), .string(backend)])])
            try await exportFake(on: server, name: backend, path: bookPath,
                                 interface: "org.gnome.evolution.dataserver.AddressBook",
                                 methods: [try fakeMethod("GetContact", input: [.string("contact-1")],
                                                          output: [.string(vcard)]),
                                           try fakeMethod("Refresh", output: [.string("malformed")])],
                                 properties: [.init(name: "Revision", type: .string, get: { .string("2026-12-03") })])

            let factory = try EvolutionDataServer.AddressBookFactory(connection: client)
            let opened = try await factory.openAddressBook(sourceUid: "system-address-book")
            #expect(opened.objectPath == bookPath)
            #expect(opened.busName == backend)

            let book = try EvolutionDataServer.AddressBook(connection: client, destination: opened.busName,
                                                           path: opened.objectPath)
            #expect(try await book.getContact(uid: "contact-1") == vcard)
            #expect(try await book.revision == "2026-12-03")
            await expectMalformedReply { try await book.refresh() }
        }
    }

    @Test func calendarAndSource() async throws {
        try await withServiceConnections { server, client in
            let calendarPath = "/org/gnome/evolution/dataserver/Subprocess/Backend/Calendar/1/2"
            let backend = "org.gnome.evolution.dataserver.Calendar8.Backend1"
            try await exportFake(on: server, name: "org.gnome.evolution.dataserver.Calendar8",
                                 path: "/org/gnome/evolution/dataserver/CalendarFactory",
                                 interface: "org.gnome.evolution.dataserver.CalendarFactory",
                                 methods: [try fakeMethod("OpenTaskList", input: [.string("system-task-list")],
                                                          output: [.string(calendarPath), .string(backend)])])
            try await exportFake(on: server, name: backend, path: calendarPath,
                                 interface: "org.gnome.evolution.dataserver.Calendar",
                                 methods: [try fakeMethod("GetObject", input: [.string("task-1"), .string("")],
                                                          output: [.string("BEGIN:VTODO\r\nUID:task-1\r\nEND:VTODO")])])
            let status = FakePropertyValue(.string("Disconnected"))
            try await exportFake(on: server, name: "org.gnome.evolution.dataserver.Sources5",
                                 path: "/org/gnome/evolution/dataserver/SourceManager/Source_1",
                                 interface: "org.gnome.evolution.dataserver.Source",
                                 properties: [.init(name: "UID", type: .string, get: { .string("system-task-list") }),
                                              status.property("ConnectionStatus", type: .string)])

            let factory = try EvolutionDataServer.CalendarFactory(connection: client)
            let opened = try await factory.openTaskList(sourceUid: "system-task-list")
            let tasks = try EvolutionDataServer.Calendar(connection: client, destination: opened.busName,
                                                         path: opened.objectPath)
            #expect(try await tasks.getObject(uid: "task-1", rid: "") == "BEGIN:VTODO\r\nUID:task-1\r\nEND:VTODO")

            let source = try EvolutionDataServer.Source(connection: client,
                                                        path: "/org/gnome/evolution/dataserver/SourceManager/Source_1")
            #expect(try await source.uid == "system-task-list")
            try await source.setConnectionStatus("Connected")
            #expect(try await source.connectionStatus == "Connected")
            #expect(await status.value == .string("Connected"))
        }
    }
}
