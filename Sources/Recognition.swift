import Foundation
import ImageIO
import Vision

func loadImage(_ path: String) throws -> CGImage {
    let url = URL(fileURLWithPath: path)
    guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
          values.isRegularFile == true,
          let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw Failure.input }
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetCount(source) > 0,
          let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = metadata[kCGImagePropertyPixelWidth] as? Int,
          let height = metadata[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0 else { throw Failure.image }

    // Apply EXIF orientation before calculating any crop, at the original resolution.
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: max(width, height)
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
          CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw Failure.image }
    return image
}

struct Hit {
    let text: String
    let confidence: Float
    let box: CGRect  // Normalized to the crop, with Vision's bottom-left origin.
}

func detect(_ image: CGImage) throws -> [Hit] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    try VNImageRequestHandler(cgImage: image).perform([request])
    guard let observations = request.results else { throw Failure.recognition }
    return observations.compactMap { observation in
        guard let candidate = observation.topCandidates(1).first else { return nil }
        let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return Hit(text: text, confidence: candidate.confidence, box: observation.boundingBox)
    }
}

func regions(in image: CGImage, options: Options) -> [CGRect] {
    let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    let width = ceil(full.width * 0.4)
    let height = ceil(full.height / 3)
    var regions = [full]
    if options.bottom {
        regions.append(CGRect(x: 0, y: full.height - height, width: full.width, height: height))
    }
    if options.corners {
        for y in [0, full.height - height] {
            for x in [0, full.width - width] {
                regions.append(CGRect(x: x, y: y, width: width, height: height))
            }
        }
    }
    return regions
}

func scan(_ image: CGImage, options: Options, recognize: (CGImage) throws -> [Hit]) throws -> [Line] {
    var lines = [Line]()
    let areas = regions(in: image, options: options)
    for (index, area) in areas.enumerated() {
        do {
            let hits = try autoreleasepool {
                guard let crop = index == 0 ? image : image.cropping(to: area) else {
                    throw Failure.recognition
                }
                return try recognize(crop)
            }
            for hit in hits {
                let line = Line(hit, crop: area, full: areas[0])
                if index > 0, let match = lines.firstIndex(where: { $0.duplicates(line) }) {
                    if line.confidence > lines[match].confidence { lines[match] = line }
                } else {
                    lines.append(line)
                }
            }
        } catch {
            throw Failure.recognition
        }
    }
    return readingOrder(lines)
}
