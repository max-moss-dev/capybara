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

@Suite struct FixedRatioRegionTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func aTallRegionStartsFullHeightInTheMiddle() {
        let region = FixedRatioRegion.largest(in: screen, ratio: 9.0 / 16.0)
        #expect(region.height == 900)
        #expect(abs(region.width - 506.25) < 0.001)
        #expect(abs(region.midX - 720) < 0.001)
        #expect(FixedRatioRegion.guides(of: region, in: screen).isSuperset(of: [.centerX, .top, .bottom]))
    }

    @Test func aWideRegionFillsTheWidth() {
        let region = FixedRatioRegion.largest(in: screen, ratio: 16.0 / 9.0)
        #expect(region.width == 1440)
        #expect(abs(region.height - 810) < 0.001)
        #expect(abs(region.midY - 450) < 0.001)
    }

    @Test func movingClingsToTheMiddle() {
        let start = CGRect(x: 100, y: 0, width: 500, height: 500)
        let moved = FixedRatioRegion.move(start, by: CGSize(width: 365, height: 200), in: screen)
        // 100 + 365 puts the middle at 715: five points from 720, so it clings.
        #expect(moved.midX == 720)
        #expect(moved.midY == 450)
        #expect(FixedRatioRegion.guides(of: moved, in: screen).isSuperset(of: [.centerX, .centerY]))
    }

    @Test func movingFarFromTheMiddleDoesNotCling() {
        let start = CGRect(x: 100, y: 100, width: 500, height: 500)
        let moved = FixedRatioRegion.move(start, by: CGSize(width: 300, height: 0), in: screen)
        #expect(moved.minX == 400)
    }

    @Test func movingClingsToAnEdgeAndStaysOnTheScreen() {
        let start = CGRect(x: 100, y: 100, width: 500, height: 500)
        #expect(FixedRatioRegion.move(start, by: CGSize(width: -95, height: 0), in: screen).minX == 0)
        #expect(FixedRatioRegion.move(start, by: CGSize(width: -500, height: 0), in: screen).minX == 0)
        #expect(FixedRatioRegion.move(start, by: CGSize(width: 5000, height: 0), in: screen).maxX == 1440)
    }

    @Test func resizingKeepsTheRatioAndTheOppositeCorner() {
        let start = CGRect(x: 500, y: 100, width: 225, height: 400)
        let grown = FixedRatioRegion.resize(start, corner: .topRight, to: CGPoint(x: 950, y: 600), ratio: 9.0 / 16.0, in: screen)
        #expect(grown.minX == 500 && grown.minY == 100)
        #expect(abs(grown.width / grown.height - 9.0 / 16.0) < 0.001)
        #expect(grown.width >= 450)
    }

    @Test func resizingStaysOnTheScreenAndKeepsAMinimum() {
        let start = CGRect(x: 500, y: 100, width: 225, height: 400)
        let big = FixedRatioRegion.resize(start, corner: .topRight, to: CGPoint(x: 5000, y: 5000), ratio: 9.0 / 16.0, in: screen)
        #expect(big.maxY <= 900 + 0.001 && big.maxX <= 1440)
        let tiny = FixedRatioRegion.resize(start, corner: .bottomLeft, to: CGPoint(x: 724, y: 499), ratio: 9.0 / 16.0, in: screen)
        #expect(tiny.width >= 80)
    }
}
