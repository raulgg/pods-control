import Testing

@testable import AirPodsControlCore

@Suite("Apple audio products")
struct AppleAudioProductsTests {
  @Test(
    "Identifies product families from Bluetooth and marketing model identifiers",
    arguments: [
      ("BTHeadphones76,8231", SupportReportDeviceFamily.airPods),
      ("btheadphones76,8231", .airPods),
      ("BTHeadphones76,8240", .airPods),
      ("BTHeadphones76,8246", .airPods),
      ("BTHeadphones76,8210", .beats),
      ("BTHeadphones76,60000", .unknownApple),
      ("AirPodsTest1,1", .airPods),
      ("BeatsTest1,1", .beats),
    ]
  )
  func identifiesFamily(
    modelIdentifier: String,
    expected: SupportReportDeviceFamily
  ) {
    #expect(AppleAudioProducts.family(for: modelIdentifier) == expected)
  }

  @Test(
    "Rejects missing, non-Apple, malformed, and oversized identifiers",
    arguments: [
      nil, "BTHeadphones123,456", "BTHeadphones76,8231,0",
      "BTHeadphones76,4294975527", "BTHeadphones76,65536",
    ] as [String?]
  )
  func rejectsInvalidIdentifier(_ modelIdentifier: String?) {
    #expect(AppleAudioProducts.family(for: modelIdentifier) == nil)
    #expect(AppleAudioProducts.product(for: modelIdentifier) == nil)
  }

  @Test(
    "Names both AirPods 5 CoreTypes product IDs",
    arguments: [8240, 8246]
  )
  func namesAirPods5(_ productID: Int) throws {
    let product = try #require(
      AppleAudioProducts.product(for: "BTHeadphones76,\(productID)")
    )
    #expect(product.family == .airPods)
    #expect(product.modelName == "AirPods 5")
    #expect(product.bluetoothProductID == productID)
  }

  @Test("Keeps unknown Apple product IDs available for exploratory reports")
  func preservesUnknownAppleProduct() throws {
    let unknown = try #require(AppleAudioProducts.product(for: "BTHeadphones76,60000"))
    #expect(unknown.family == .unknownApple)
    #expect(unknown.modelName == nil)
    #expect(unknown.bluetoothProductID == 60000)
  }

  @Test(
    "Recognizes only decodable identifiers from other vendors as non-Apple",
    arguments: [
      ("BTHeadphones1356,3571", true),
      ("btheadphones1356,3571", true),
      ("BTHeadphones0,0", true),
      ("BTHeadphones76,8231", false),
      ("BTHeadphones76,60000", false),
      ("AirPodsTest1,1", false),
      ("", false),
      ("BTHeadphones", false),
      ("BTHeadphones1356", false),
      ("BTHeadphones1356,", false),
      ("BTHeadphones1356,3571,0", false),
      ("BTHeadphones65536,3571", false),
      ("WH-1000XM6", false),
    ]
  )
  func recognizesNonAppleVendor(modelIdentifier: String, expected: Bool) {
    #expect(AppleAudioProducts.isKnownNonApple(modelIdentifier) == expected)
  }
}
