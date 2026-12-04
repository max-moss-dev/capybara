import CoreGraphics
import Testing
@testable import Orc

@Suite struct RecordFormatTests {
    @Test func aRatioCutsTheCentreOfTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        #expect(RecordRatio.wide.fit(in: screen) == CGRect(x: 0, y: 45, width: 1440, height: 810))
        #expect(RecordRatio.square.fit(in: screen) == CGRect(x: 270, y: 0, width: 900, height: 900))
        #expect(RecordRatio.tall.fit(in: screen).width == 506)
        #expect(RecordRatio.original.fit(in: screen) == screen)
    }

    @Test func theAreaKeepsItsCentre() {
        let area = CGRect(x: 100, y: 100, width: 400, height: 200)
        #expect(RecordRatio.square.fit(in: area) == CGRect(x: 200, y: 100, width: 200, height: 200))
    }

    @Test func qualityScalesTheLongerSide() {
        let size = RecordFormat(ratio: .wide, quality: .uhd).outputSize(source: CGSize(width: 2880, height: 1620), ratioApplied: true)
        #expect(size == CGSize(width: 3840, height: 2160))
        let tall = RecordFormat(ratio: .tall, quality: .hd).outputSize(source: CGSize(width: 900, height: 1600), ratioApplied: true)
        #expect(tall == CGSize(width: 1080, height: 1920))
    }

    @Test func originalKeepsTheCapturedSize() {
        #expect(RecordFormat(ratio: .wide, quality: .original).outputSize(source: CGSize(width: 2880, height: 1620), ratioApplied: true) == nil)
    }

    @Test func aWindowIsFittedIntoTheRatioCanvas() {
        let canvas = RecordFormat(ratio: .square, quality: .hd).outputSize(source: CGSize(width: 1600, height: 1000), ratioApplied: false)
        #expect(canvas == CGSize(width: 1920, height: 1920))
    }
}
