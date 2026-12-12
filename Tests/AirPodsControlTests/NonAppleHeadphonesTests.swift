import CoreAudio
import Foundation
import Testing

@testable import AirPodsControlCore

// Matches what a Sony WH-1000XM6 reports: another vendor's identifier, one
// "Normal" mode, and no readable current mode. Both setters exist so a test can
// prove that no command reaches them.
private func nonAppleHeadset() -> FakeRawDevice {
  FakeRawDevice(
    name: "Sony Headset",
    modes: [rawListeningModeValues[.off]!],
    mode: nil,
    conversationAwarenessSupported: false,
    modelIdentifier: "BTHeadphones1356,3571"
  )
}

// Runs a command through the same discovery and selection layers as main.swift,
// with only the system objects replaced.
private struct FakeSystem {
  static let nonAppleAudioID: AudioDeviceID = 41
  static let beatsAudioID: AudioDeviceID = 42

  let nonApple = nonAppleHeadset()
  let backend = FakeAudioRoutingBackend()
  let context: FakeContext
  let controller: IOBluetoothStatusController

  init(connectsBeats: Bool = false) {
    context = FakeContext(devices: [nonApple], currentDevice: nonApple)
    backend.outputDefaults = [.value(Self.nonAppleAudioID)]

    var inventory = [
      FakeInventoryEndpoint(
        audioDeviceID: Self.nonAppleAudioID,
        bluetoothDevice: EqualBluetoothObject(identity: 1),
        manufacturer: .value("Sony"),
        name: .value("Sony Headset"),
        appleAudioDevice: .value(false),
        listeningModePresent: false
      ),
    ]
    if connectsBeats {
      inventory.append(
        FakeInventoryEndpoint(
          audioDeviceID: Self.beatsAudioID,
          bluetoothDevice: EqualBluetoothObject(identity: 2),
          name: .value("Gym Beats"),
          appleAudioDevice: .value(true),
          listeningMode: .value(3)
        )
      )
      backend.listeningModeSupport[Self.beatsAudioID] = .value(0b011)
      backend.listeningModeSettable[Self.beatsAudioID] = .value(true)
      backend.listeningModeWriteResult = .success
      backend.appliesListeningModeWrites = true
    }
    (controller, _) = makeBluetoothController(inventory: inventory, backend: backend)
  }

  func run(_ arguments: [String]) throws -> CommandOutcome {
    let invocation = try parseInvocation(arguments)
    if ListeningModeCommand(invocation.command) != nil {
      return CommandExecution.executeListeningMode(
        invocation,
        resolveSession: { command, name, logger in
          let avDevices: [PrivateAudioDevice]
          switch operationalController(logger: logger)
            .resolveDevices(named: nil, policy: .allOrExact)
          {
          case let .selected(devices): avDevices = devices
          case .noDevice, .ambiguousDevice: avDevices = []
          }
          return ListeningModeBootstrap.resolve(
            command: command,
            named: name,
            avDevices: avDevices,
            logger: logger,
            chooseAmbiguous: { _ in .unavailable },
            loadHAL: { .init(.success(controller)) }
          )
        }
      )
    }
    return CommandExecution.execute(
      invocation,
      resolveDevices: { name, policy, logger in
        switch invocation.command {
        case .status:
          return .statusDevices(
            from: controller.resolveDevices(named: name, policy: policy)
          )
        case .supportReport:
          return .devices(
            from: PrivateAudioController(
              rawDevices: PrivateAudioDiscovery.outputDevices(
                from: context, logger: logger
              ) ?? [],
              logger: logger,
              includeDeviceNames: false
            ).resolveDevices(named: name, policy: policy)
          )
        default:
          return .devices(
            from: operationalController(logger: logger)
              .resolveDevices(named: name, policy: policy)
          )
        }
      }
    )
  }

  private func operationalController(logger: DebugLogger) -> PrivateAudioController {
    PrivateAudioController(
      endpoints: PrivateAudioDiscovery.contextEndpoints(from: context, logger: logger),
      logger: logger
    )
  }
}

private func isCompatible(_ object: AnyObject) -> Bool {
  PrivateAudioDevice.compatible(
    object: object,
    sources: [.contextSingular],
    index: 0,
    logger: DebugLogger(enabled: false)
  ) != nil
}

@Suite("Non-Apple headphones")
struct NonAppleHeadphonesTests {
  @Test(
    "Every command reports no-device and writes nothing",
    arguments: [
      ["status"],
      ["--device", "Sony Headset", "status"],
      ["listening-mode", "get"],
      ["listening-mode", "list"],
      ["listening-mode", "set", "off"],
      ["--device", "Sony Headset", "listening-mode", "set", "off"],
      ["listening-mode", "set", "transparency"],
      ["listening-mode", "cycle"],
      ["listening-mode", "cycle", "--modes", "off,transparency"],
      ["conversation-awareness", "get"],
      ["conversation-awareness", "set", "on"],
      ["conversation-awareness", "set", "off"],
      ["support-report", "--no-write-tests"],
      ["support-report", "--with-write-tests"],
    ]
  )
  func everyCommandReportsNoDevice(arguments: [String]) throws {
    // The write-test runner installs process-wide signal handlers if it starts.
    supportReportSignalMonitorLock.lock()
    defer { supportReportSignalMonitorLock.unlock() }

    let system = FakeSystem()
    let outcome = try system.run(arguments)

    #expect(outcome.terminalReason == .noDevice)
    #expect(outcome.exitCode == 1)
    #expect(system.nonApple.listeningModeSetCount == 0)
    #expect(system.nonApple.conversationAwarenessSetCount == 0)
    #expect(system.backend.listeningModeWrites.isEmpty)
  }

  @Test(
    "Listening-mode commands use the compatible device when another is selected",
    arguments: [
      (["listening-mode", "get"], "transparency", nil),
      (["listening-mode", "list"], "transparency,noise-cancellation", nil),
      (["listening-mode", "set", "noise-cancellation"], "ok", 2),
      (["listening-mode", "cycle"], "noise-cancellation", 2),
    ] as [([String], String, UInt32?)]
  )
  func listeningModeUsesCompatibleDevice(
    arguments: [String],
    expectedPlain: String,
    expectedWrite: UInt32?
  ) throws {
    let system = FakeSystem(connectsBeats: true)
    let outcome = try system.run(arguments)

    #expect(outcome.terminalReason == .success)
    #expect(outcome.plain == expectedPlain)
    #expect(outcome.payload["device"] as? String == "Gym Beats")
    #expect(
      system.backend.listeningModeWrites.map(\.0)
        == (expectedWrite == nil ? [] : [FakeSystem.beatsAudioID])
    )
    #expect(system.backend.listeningModeWrites.first?.1 == expectedWrite)
    #expect(system.nonApple.listeningModeSetCount == 0)
  }

  @Test("Rejects a named non-Apple headset without falling back")
  func namedNonAppleHeadsetDoesNotFallBack() throws {
    let system = FakeSystem(connectsBeats: true)
    let outcome = try system.run([
      "--device", "Sony Headset", "listening-mode", "set", "off",
    ])

    #expect(outcome.terminalReason == .noDevice)
    #expect(system.nonApple.listeningModeSetCount == 0)
    #expect(system.backend.listeningModeWrites.isEmpty)
  }

  // An empty mode list is what AirPods can briefly report after one earbud is
  // removed.
  @Test(
    "Accepts Apple, missing, and unrecognized model identifiers",
    arguments: [
      "BTHeadphones76,8231", "BTHeadphones76,60000", nil, "", "WH-1000XM6",
      "BTHeadphones", "BTHeadphones1356", "BTHeadphones1356,3571,0",
      "BTHeadphones65536,3571",
    ] as [String?],
    [Array(rawListeningModeValues.values), []]
  )
  func acceptsIdentifiersThatNameNoOtherVendor(
    modelIdentifier: String?,
    modes: [String]
  ) {
    #expect(
      isCompatible(
        FakeRawDevice(name: "AirPods", modes: modes, modelIdentifier: modelIdentifier)
      )
    )
  }

  @Test("Accepts a device without a model identifier selector")
  func acceptsDeviceWithoutModelIdentifierSelector() {
    let device = FakeMissingConversationAwarenessStateRawDevice()
    #expect(!device.responds(to: NSSelectorFromString("modelID")))
    #expect(isCompatible(device))
  }
}
