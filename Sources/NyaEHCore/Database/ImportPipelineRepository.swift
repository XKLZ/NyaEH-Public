// 本文件定义导入流水线持久化边界。

import Foundation

protocol ImportPipelineRepository {
    func recoverInterruptedWork() throws
    func reconcile(books: [LibraryBook]) throws
    func createBatchFromPendingItems() throws -> ImportPipelineBatch?
    func fetchActiveBatch() throws -> ImportPipelineBatch?
    func fetchItems(batchID: ImportPipelineBatch.ID) throws -> [ImportPipelineItem]
    func fetchAllItems() throws -> [ImportPipelineItem]
    func fetchItem(bookID: LibraryBook.DatabaseID) throws -> ImportPipelineItem?
    func importReviewMembers(batchID: Int64) throws -> [ImportReviewMember]
    func importReviewHistory() throws -> [ImportPipelineBatch]
    @discardableResult func saveImportReviewMember(_ member: ImportReviewMember) throws -> ImportReviewMember
    func prepareImportReviewRescan(batchID: Int64, bookID: Int64, revision: Int) throws -> ImportReviewMember
    func commitImportReview(batchID: Int64, expectedRevisions: [Int64: Int]) throws
    func importLocalOnlyBookIDs() throws -> Set<Int64>
    func updateBatch(_ batch: ImportPipelineBatch) throws
    func updateItem(_ item: ImportPipelineItem) throws
}
