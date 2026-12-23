import AVFoundation
import Photos

/// The pictures inside the Photos app. macOS asks you once whether that's all right.
nonisolated final class PhotosLibrary: @unchecked Sendable {
    // Written once, before anyone reads it.
    private var assets: [PHAsset] = []
    private let manager = PHImageManager.default()

    /// Asks, if it has to, and returns everything in there. Nothing if the answer is no.
    @concurrent func load() async -> [Item] {
        guard Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") != nil else { return [] }
        let answer = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard answer == .authorized || answer == .limited else { return [] }
        let found = PHAsset.fetchAssets(with: nil)
        var items: [Item] = [], list: [PHAsset] = []
        list.reserveCapacity(found.count)
        found.enumerateObjects { asset, _, _ in
            guard asset.mediaType == .image || asset.mediaType == .video else { return }
            items.append(Item(place: .asset(list.count), name: "", date: asset.creationDate?.timeIntervalSinceReferenceDate ?? 0,
                              width: Int32(clamping: asset.pixelWidth), height: Int32(clamping: asset.pixelHeight), isVideo: asset.mediaType == .video,
                              isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot), key: Key("photos|\(asset.localIdentifier)|\(asset.modificationDate?.timeIntervalSince1970 ?? 0)")))
            list.append(asset)
        }
        assets = list
        return items
    }

    /// Only an opened photo may be fetched from iCloud. For the wall, what's on this Mac is enough.
    func image(_ i: Int, longest: Int, original: Bool) -> CGImage? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = original ? .highQualityFormat : .fastFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = original
        var result: CGImage?
        manager.requestImage(for: assets[i], targetSize: CGSize(width: longest, height: longest), contentMode: .aspectFit, options: options) { image, _ in
            result = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return result
    }

    func video(_ i: Int) async -> AVAsset? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        final class Box: @unchecked Sendable { var asset: AVAsset? }
        let box = Box()
        await withCheckedContinuation { done in
            manager.requestAVAsset(forVideo: assets[i], options: options) { asset, _, _ in box.asset = asset; done.resume() }
        }
        return box.asset
    }

    /// Into its recently deleted album. macOS asks you first. False if you said no.
    @concurrent func remove(_ list: [Int]) async -> Bool {
        let gone = list.filter(assets.indices.contains).map { assets[$0] }
        guard !gone.isEmpty else { return false }
        return (try? await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(gone as NSArray) }) != nil
    }

    func name(_ i: Int) -> String { PHAssetResource.assetResources(for: assets[i]).first?.originalFilename ?? "" }
}
