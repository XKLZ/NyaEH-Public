// 本文件定义 GalleryMetadataRepository 数据访问协议，隔离服务层和具体 SQLite 实现。

import Foundation

protocol GalleryMetadataRepository {
    func fetch(hash: String) throws -> GalleryMetadata?
    func upsert(_ metadata: GalleryMetadata) throws -> GalleryMetadata
    func fetch(for book: LibraryBook) throws -> GalleryMetadata?
    func candidates(hash: String) throws -> [GalleryMetadata]
    func bind(_ metadata: GalleryMetadata, to book: LibraryBook) throws -> GalleryMetadata
    func clear(for book: LibraryBook) throws
    func delete(hash: String) throws
}

extension GalleryMetadataRepository {
    func fetch(for book: LibraryBook) throws -> GalleryMetadata? { try fetch(hash: book.hash) }
    func candidates(hash: String) throws -> [GalleryMetadata] { try fetch(hash: hash).map { [$0] } ?? [] }
    func bind(_ metadata: GalleryMetadata, to book: LibraryBook) throws -> GalleryMetadata { try upsert(metadata) }
    func clear(for book: LibraryBook) throws { try delete(hash: book.hash) }
}
