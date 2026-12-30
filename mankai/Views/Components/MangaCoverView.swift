//
//  MangaCoverView.swift
//  mankai
//
//  Created by Travis XU on 27/6/2025.
//

import ImageIO
import SwiftUI

struct MangaCoverView: View {
    private struct CoverRequest: Equatable {
        let coverUrl: String
        let pluginID: String
    }

    private static let thumbnailMaxPixelSize: CGFloat = 1024

    let coverUrl: String?
    let plugin: Plugin?
    var tag: String? = nil
    var tagColor: Color? = nil
    var cornerRadius: CGFloat? = nil

    @State private var loadedCover: (request: CoverRequest, image: UIImage)?
    @State private var isLoading = false

    private var coverRequest: CoverRequest? {
        guard let coverUrl, let plugin else { return nil }
        return CoverRequest(coverUrl: coverUrl, pluginID: plugin.id)
    }

    private var image: UIImage? {
        guard let loadedCover, loadedCover.request == coverRequest else { return nil }
        return loadedCover.image
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image = image {
                GeometryReader { proxy in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                }

            } else if isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGray6))
            } else {
                Group {
                    if #available(iOS 18.0, *) {
                        Image(systemName: "photo.badge.exclamationmark")
                    } else {
                        Image(systemName: "exclamationmark.circle.fill")
                    }
                }
                .font(.title2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemGray6))
            }

            if let tag = tag, !tag.isEmpty { tagView(tag) }
        }
        .clipShape(RoundedRectangle(cornerRadius: effectiveCornerRadius))
        .task(id: coverRequest) { await loadImage() }
    }

    @ViewBuilder private func tagView(_ tag: String) -> some View {
        let color = tagColor ?? .green

        if #available(iOS 26.0, *) {
            Text(tag).font(.caption).fontWeight(.semibold).foregroundColor(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .glassEffect(
                    .clear.tint(color), in: RoundedRectangle(cornerRadius: effectiveCornerRadius)
                )
                .padding(effectiveCornerRadius / 4)
        } else {
            Text(tag).font(.caption).fontWeight(.semibold).foregroundColor(.white)
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(
                    UnevenRoundedRectangle(
                        topLeadingRadius: effectiveCornerRadius, bottomLeadingRadius: 0,
                        bottomTrailingRadius: effectiveCornerRadius, topTrailingRadius: 0
                    )
                    .fill(color.opacity(0.8)))
        }
    }

    static var defaultCornerRadius: CGFloat {
        if #available(iOS 26.0, *) { return 12 }
        return 8
    }

    private var effectiveCornerRadius: CGFloat { cornerRadius ?? Self.defaultCornerRadius }

    private func loadImage() async {
        guard let coverRequest, let plugin, loadedCover?.request != coverRequest else { return }

        isLoading = true
        defer { isLoading = false }

        do {
            let data: Data
            let coverUrl = coverRequest.coverUrl
            let cover = ChapterImage(url: coverUrl)

            if URL(string: coverUrl)?.scheme == "mankai-download" {
                data = try await DownloadPlugin.shared.getImage(cover)
            } else if plugin.supports(.image) {
                do {
                    try Task.checkCancellation()
                    data = try await plugin.getImage(cover)
                } catch is CancellationError { throw CancellationError() } catch {
                    data = try await DownloadPlugin.shared.getCover(coverUrl, pluginId: plugin.id)
                }
            } else {
                data = try await DownloadPlugin.shared.getCover(coverUrl, pluginId: plugin.id)
            }

            try Task.checkCancellation()

            if let thumbnail = Self.downsampledThumbnail(data: data) {
                loadedCover = (coverRequest, thumbnail)
            }
        } catch is CancellationError { return } catch {
            // Keep the existing failed-image state when neither source can load the cover.
        }
    }

    private static func downsampledThumbnail(data: Data) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return nil
        }

        let thumbnailOptions =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixelSize
            ] as CFDictionary

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else {
            return nil
        }

        return UIImage(cgImage: cgImage)
    }
}
