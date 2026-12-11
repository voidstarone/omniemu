import Foundation

/// The artwork loader the grids share and the downloader for missing
/// thumbnails. The loader is fixed at launch (grid controllers hold it);
/// the downloader's lookup is rebuilt when Preferences change its inputs.
@MainActor
final class ArtworkServices {
    let loader: ArtworkImageLoader
    private(set) var fetcher: ArtworkFetcher

    init(config: AppConfig) {
        let resolver = Self.makeResolver(config)
        loader = ArtworkImageLoader(resolver: resolver)
        fetcher = Self.makeFetcher(config, resolver: resolver)
    }

    /// Rebuilds the downloader's lookup for new folders, paths or thumbnail
    /// systems. Existing grid controllers keep the launch-time loader.
    func rebuildLookup(for config: AppConfig) {
        fetcher = Self.makeFetcher(config, resolver: Self.makeResolver(config))
    }

    private static func makeResolver(_ config: AppConfig) -> ArtworkResolver {
        ArtworkResolver(artworkDirectories: AppConfigChanges.artworkDirectories(config), paths: config.paths)
    }

    private static func makeFetcher(_ config: AppConfig, resolver: ArtworkResolver) -> ArtworkFetcher {
        ArtworkFetcher(thumbnailSystems: config.thumbnailSystems, resolver: resolver, paths: config.paths)
    }
}
