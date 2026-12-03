#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// 把设计稿（白底、带烘焙阴影）处理成 macOS 图标：
// 1) 从四角 flood fill，将连通的浅色背景与阴影变透明（图标内部的白色保持不动）
// 2) 按深色主体的 bounding box 裁剪，缩放到 824pt 并居中放进 1024pt 透明画布
// 3) 同时输出 256pt 的 README logo

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write(Data("用法: swift scripts/prepare-icon.swift <源图> <1024图标> [256 logo]\n".utf8))
    exit(2)
}
let sourcePath = args[1]
let iconPath = args[2]
let logoPath = args.count > 3 ? args[3] : nil

guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: sourcePath) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
else {
    FileHandle.standardError.write(Data("无法读取源图: \(sourcePath)\n".utf8))
    exit(1)
}

let width = image.width
let height = image.height
let colorSpace = CGColorSpaceCreateDeviceRGB()
let bytesPerRow = width * 4
var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)

// 统一转成 RGBA8。Quartz 位图上下翻转不影响 bbox 计算，读取时再反转行序。
pixels.withUnsafeMutableBytes { buffer in
    guard let context = CGContext(
        data: buffer.baseAddress,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("无法创建绘图上下文")
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
}

@inline(__always)
func byteIndex(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }

// 取四角像素估计背景色（通常是纯白）。
var background = (r: 255, g: 255, b: 255)
if width > 0, height > 0 {
    let corners = [(0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1)]
    var sum = (r: 0, g: 0, b: 0)
    for (x, y) in corners {
        let i = byteIndex(x, y)
        sum.r += Int(pixels[i])
        sum.g += Int(pixels[i + 1])
        sum.b += Int(pixels[i + 2])
    }
    background = (sum.r / 4, sum.g / 4, sum.b / 4)
}

// 只有足够亮、且接近背景色的像素才算背景；深色图标主体不会被误伤。
@inline(__always)
func isBackground(_ index: Int) -> Bool {
    let r = Int(pixels[index])
    let g = Int(pixels[index + 1])
    let b = Int(pixels[index + 2])
    // 亮度门槛挡住深色图标主体；放宽阈值把圆角边缘的抗锯齿和阴影一起去掉。
    guard max(r, g, b) >= 160 else { return false }
    return abs(r - background.r) <= 80 && abs(g - background.g) <= 80 && abs(b - background.b) <= 80
}

// 从四条边向内 flood fill，只清除与画布边缘连通的背景/阴影。
var visited = [Bool](repeating: false, count: width * height)
var queue: [Int] = []
queue.reserveCapacity(width * height / 4)

func enqueue(_ x: Int, _ y: Int) {
    guard x >= 0, x < width, y >= 0, y < height else { return }
    let pixel = y * width + x
    guard !visited[pixel] else { return }
    visited[pixel] = true
    let index = pixel * 4
    guard isBackground(index) else { return }
    // premultipliedLast 的透明像素必须把 RGB 也清零。
    pixels[index] = 0
    pixels[index + 1] = 0
    pixels[index + 2] = 0
    pixels[index + 3] = 0
    queue.append(pixel)
}

for x in 0..<width {
    enqueue(x, 0)
    enqueue(x, height - 1)
}
for y in 0..<height {
    enqueue(0, y)
    enqueue(width - 1, y)
}

var head = 0
while head < queue.count {
    let pixel = queue[head]
    head += 1
    let x = pixel % width
    let y = pixel / width
    enqueue(x - 1, y)
    enqueue(x + 1, y)
    enqueue(x, y - 1)
    enqueue(x, y + 1)
}

// 用较暗的像素定位图标主体，避免把外圈阴影算进裁剪范围。
var minX = width, minY = height, maxX = -1, maxY = -1
for y in 0..<height {
    for x in 0..<width {
        let index = byteIndex(x, y)
        guard pixels[index + 3] > 0 else { continue }
        let r = Int(pixels[index])
        let g = Int(pixels[index + 1])
        let b = Int(pixels[index + 2])
        let luma = (r * 299 + g * 587 + b * 114) / 1000
        guard luma < 180 else { continue }
        minX = min(minX, x)
        minY = min(minY, y)
        maxX = max(maxX, x)
        maxY = max(maxY, y)
    }
}
guard maxX >= minX, maxY >= minY else {
    FileHandle.standardError.write(Data("没有找到图标主体\n".utf8))
    exit(1)
}

// 向内缩进几像素，裁掉圆角自带的浅色高光边与烘焙阴影；缩放后仍填满图标内容区。
let padding = -6
let cropMinX = max(0, minX - padding)
let cropMinY = max(0, minY - padding)
let cropMaxX = min(width - 1, maxX + padding)
let cropMaxY = min(height - 1, maxY + padding)
let cropWidth = cropMaxX - cropMinX + 1
let cropHeight = cropMaxY - cropMinY + 1

// 提取裁剪区域并反转行序，得到 row 0 在上的 CGImage。
var cropped = [UInt8](repeating: 0, count: cropWidth * cropHeight * 4)
for y in 0..<cropHeight {
    let sourceY = cropMinY + (cropHeight - 1 - y)
    let sourceRow = sourceY * bytesPerRow + cropMinX * 4
    let targetRow = y * cropWidth * 4
    for i in 0..<(cropWidth * 4) {
        cropped[targetRow + i] = pixels[sourceRow + i]
    }
}

// 圆角边缘会残留一圈低饱和的浅色高光/阴影；只清理外圈 4px，避免缩放出白边。
// 深色图标主体亮度低，蓝/绿图形饱和度高，都不会被误删。
let edgeBand = 4
for y in 0..<cropHeight {
    for x in 0..<cropWidth {
        guard min(x, y, cropWidth - 1 - x, cropHeight - 1 - y) <= edgeBand else { continue }
        let index = (y * cropWidth + x) * 4
        let r = Int(cropped[index])
        let g = Int(cropped[index + 1])
        let b = Int(cropped[index + 2])
        let luma = (r * 299 + g * 587 + b * 114) / 1000
        let saturation = max(r, g, b) - min(r, g, b)
        if luma > 90, saturation < 30 {
            cropped[index] = 0
            cropped[index + 1] = 0
            cropped[index + 2] = 0
            cropped[index + 3] = 0
        }
    }
}

guard let provider = CGDataProvider(data: Data(cropped) as CFData),
      let croppedImage = CGImage(
          width: cropWidth,
          height: cropHeight,
          bitsPerComponent: 8,
          bitsPerPixel: 32,
          bytesPerRow: cropWidth * 4,
          space: colorSpace,
          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
          provider: provider,
          decode: nil,
          shouldInterpolate: true,
          intent: .defaultIntent
      )
else {
    FileHandle.standardError.write(Data("无法创建裁剪图像\n".utf8))
    exit(1)
}

func makeCanvas(_ side: Int, image: CGImage, content: Int) -> CGImage? {
    guard let context = CGContext(
        data: nil,
        width: side,
        height: side,
        bitsPerComponent: 8,
        bytesPerRow: side * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    // 自动分配的位图不保证清零，先明确清成透明。
    context.clear(CGRect(x: 0, y: 0, width: side, height: side))
    context.interpolationQuality = .high
    // 按长边等比缩放并居中，避免非正方形源图被拉伸。
    let scale = Double(content) / Double(max(image.width, image.height))
    let drawnWidth = Double(image.width) * scale
    let drawnHeight = Double(image.height) * scale
    context.draw(image, in: CGRect(
        x: (Double(side) - drawnWidth) / 2,
        y: (Double(side) - drawnHeight) / 2,
        width: drawnWidth,
        height: drawnHeight
    ))
    return context.makeImage()
}

func writePNG(_ image: CGImage, to path: String) throws {
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "prepare-icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法写入 \(path)"])
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "prepare-icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法编码 \(path)"])
    }
}

guard let icon = makeCanvas(1024, image: croppedImage, content: 824) else {
    FileHandle.standardError.write(Data("无法生成 1024 图标\n".utf8))
    exit(1)
}
try writePNG(icon, to: iconPath)

if let logoPath, let logo = makeCanvas(256, image: croppedImage, content: 206) {
    try writePNG(logo, to: logoPath)
}

print("源图 \(width)x\(height)，背景 rgb(\(background.r),\(background.g),\(background.b))")
print("主体 bbox (\(minX),\(minY))-(\(maxX),\(maxY))，裁剪 \(cropWidth)x\(cropHeight)")
print("已写出 \(iconPath)" + (logoPath.map { " 和 \($0)" } ?? ""))
