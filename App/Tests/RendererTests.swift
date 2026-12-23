import CoreImage
import GalleryModel
import Testing

@testable import LocalGallery

/// A picture with a red left half and a blue right half, 40 by 20.
private var halves: CIImage {
    let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 20, height: 20))
    let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(
        to: CGRect(x: 20, y: 0, width: 20, height: 20))
    return red.composited(over: blue)
}

private struct Pixel: Equatable {
    var red, green, blue: Int
}

/// The pixel at a place counted from the top left.
private func pixel(_ bitmap: Bitmap, _ x: Int, _ y: Int) throws -> Pixel {
    var bytes = [UInt8](repeating: 0, count: 4)
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    try bytes.withUnsafeMutableBytes { buffer in
        let context = try #require(
            CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = bitmap.image
        context.draw(
            image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
    }
    return Pixel(red: Int(bytes[0]), green: Int(bytes[1]), blue: Int(bytes[2]))
}

private func draw(_ steps: EditSteps, of image: CIImage = halves, longestSide: Int = 1000) throws -> Bitmap {
    try #require(Renderer.bitmap(steps, of: image, longestSide: longestSide))
}

@Test func noStepsChangeNothing() throws {
    let result = try draw(EditSteps())
    #expect(result.image.width == 40 && result.image.height == 20)
    #expect(try pixel(result, 5, 10).red > 200)
    #expect(try pixel(result, 35, 10).blue > 200)
}

@Test func aQuarterTurnGoesClockwise() throws {
    let result = try draw(EditSteps(angle: .init(turns: 1)))
    #expect(result.image.width == 20 && result.image.height == 40)
    // What was left is on top now.
    #expect(try pixel(result, 10, 5).red > 200)
    #expect(try pixel(result, 10, 35).blue > 200)
}

@Test func aCropCountsFromTheTopLeft() throws {
    let turned = EditSteps(angle: .init(turns: 1), crop: .init(x: 0, y: 0, width: 1, height: 0.25))
    let result = try draw(turned)
    #expect(result.image.width == 20 && result.image.height == 10)
    #expect(try pixel(result, 10, 5).red > 200)
}

@Test func straighteningKeepsTheSizeAndLeavesNoGaps() throws {
    let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 60, height: 40))
    let result = try draw(EditSteps(angle: .init(degrees: 20)), of: white)
    #expect(result.image.width == 60 && result.image.height == 40)
    for (x, y) in [(1, 1), (58, 1), (1, 38), (58, 38)] { #expect(try pixel(result, x, y).red > 240) }
}

@Test func blackAndWhiteHasNoColor() throws {
    let result = try pixel(try draw(EditSteps(mono: .init())), 5, 10)
    #expect(abs(result.red - result.green) < 4 && abs(result.green - result.blue) < 4)
}

@Test func warmthMovesFromBlueToRed() throws {
    let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
        .cropped(to: CGRect(x: 0, y: 0, width: 10, height: 10))
    let result = try pixel(try draw(EditSteps(color: .init(warmth: 1)), of: gray), 5, 5)
    #expect(result.red > result.blue + 20)
}

@Test func aLargePictureShrinksToTheLongestSide() throws {
    let result = try draw(EditSteps(), longestSide: 10)
    #expect(result.image.width == 10 && result.image.height == 5)
}

@Test func theRendererMakesAReadableJPEG() async throws {
    let context = CIContext()
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let base = try #require(context.jpegRepresentation(of: halves, colorSpace: space))
    let data = try await Renderer.jpeg(base, EditSteps(mono: .init()), 20)
    let bitmap = try #require(Bitmap.decode(data, longestSide: 100))
    #expect(bitmap.image.width == 20 && bitmap.image.height == 10)
}

/// The renderer draws a green square where the frame says the face is.
@Test(arguments: [
    EditSteps(), EditSteps(angle: .init(turns: 1)), EditSteps(angle: .init(turns: 3, degrees: 12)),
    EditSteps(angle: .init(degrees: -20)), EditSteps(crop: .init(x: 0.1, y: 0.05, width: 0.6, height: 0.7)),
    EditSteps(angle: .init(turns: 2, degrees: 8), crop: .init(x: 0.3, y: 0.3, width: 0.7, height: 0.65)),
])
func theFrameFindsAFaceInAnEditedPicture(steps: EditSteps) throws {
    let back = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 300, height: 200))
    // From the bottom in Core Image, from the top in an area.
    let mark = CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(
        to: CGRect(x: 90, y: 110, width: 30, height: 30))
    let face = FaceArea(x: 0.3, y: 0.3, width: 0.1, height: 0.15)
    let result = try draw(steps, of: mark.composited(over: back))
    let frame = PictureFrame(width: 300, height: 200, steps: steps)
    #expect(abs(frame.aspect - Double(result.image.width) / Double(result.image.height)) < 0.03)
    let area = try #require(frame.shown(face))
    func green(_ x: Double, _ y: Double) throws -> Int {
        try pixel(result, Int(x * Double(result.image.width)), Int(y * Double(result.image.height))).green
    }
    #expect(try green(area.midX, area.midY) > 200)
    // Just outside, on all four sides. A straightened square reaches a little further.
    for (x, y) in [(-0.8, 0.0), (0.8, 0.0), (0.0, -0.8), (0.0, 0.8)] {
        #expect(try green(area.midX + x * area.width, area.midY + y * area.height) < 60)
    }
}

@Test func strongColorsStay() throws {
    let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
    let picture = try #require(
        CIContext().createCGImage(halves, from: halves.extent, format: .RGBA8, colorSpace: space))
    #expect(try draw(EditSteps(), of: CIImage(cgImage: picture)).image.colorSpace?.name == CGColorSpace.displayP3)
}
