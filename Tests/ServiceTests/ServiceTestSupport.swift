import Testing
import DBus

/// Runs `body` with a server connection exporting fake services and a client connection,
/// both on the session bus, closing them afterwards.
func withServiceConnections(_ body: (_ server: DBusConnection, _ client: DBusConnection) async throws -> Void) async throws {
    let server = try await DBusConnection.connect(to: .session)
    do {
        let client = try await DBusConnection.connect(to: .session)
        do {
            try await body(server, client)
            await client.close()
        } catch {
            await client.close()
            throw error
        }
        await server.close()
    } catch {
        await server.close()
        throw error
    }
}

/// Exports one interface at `path` and takes the bus name `name` on the server connection.
func exportFake(on server: DBusConnection, name: String, path: String, interface: String,
                methods: [DBusInterfaceImplementation.Method] = [],
                properties: [DBusInterfaceImplementation.Property] = []) async throws {
    await server.export(DBusExportedObject([
        DBusInterfaceImplementation(name: try #require(DBusInterface(rawValue: interface)),
                                    methods: methods, properties: properties)
    ]), at: try #require(DBusObjectPath(rawValue: path)))
    _ = try await server.requestName(try #require(DBusBusName(rawValue: name)))
}

/// A method that checks its arguments and replies with `output`, whatever the declared signature.
func fakeMethod(_ name: String, input: [DBusMessageArgument] = [],
                output: [DBusMessageArgument] = []) throws -> DBusInterfaceImplementation.Method {
    DBusInterfaceImplementation.Method(
        name: try #require(DBusMember(rawValue: name)),
        inputSignature: DBusSignature(input.map(\.type)),
        outputSignature: DBusSignature(output.map(\.type)), handler: { call in
            #expect(call.arguments == input)
            return output
        })
}

/// A writable property whose value is kept between calls.
actor FakePropertyValue {
    private(set) var value: DBusMessageArgument

    init(_ value: DBusMessageArgument) {
        self.value = value
    }

    func set(_ newValue: DBusMessageArgument) {
        value = newValue
    }

    nonisolated func property(_ name: String, type: DBusSignature.ValueType) -> DBusInterfaceImplementation.Property {
        .init(name: name, type: type, access: .readwrite,
              get: { await self.value }, set: { await self.set($0) })
    }
}

/// Expects `operation` to fail with a `DBusProtocolError`, as a reply with the wrong signature should.
func expectMalformedReply(_ operation: () async throws -> Void,
                          sourceLocation: SourceLocation = #_sourceLocation) async {
    do {
        try await operation()
        Issue.record("Expected an invalid reply signature", sourceLocation: sourceLocation)
    } catch is DBusProtocolError {
    } catch {
        Issue.record("Expected DBusProtocolError, got \(error)", sourceLocation: sourceLocation)
    }
}
