import XCTest
@testable import MnesaCore

final class StoreTests: XCTestCase {
    let files = TestFiles()
    let url = temporaryFolder().appendingPathComponent("values.json")
    var store: FileStore<[Int]> { FileStore(url: url, version: 1, files: files) }

    func testRoundTripAndFirstLaunch() throws {
        guard case .empty = store.load() else { return XCTFail() }
        try store.save([1, 2])
        guard case .loaded([1, 2]) = store.load() else { return XCTFail() }
    }

    func testDamageFallsBackToThePreviousCopy() throws {
        try store.save([1]); try store.save([2])
        var data = try Data(contentsOf: url)
        data[data.count - 2] ^= 1
        try data.write(to: url)
        guard case .recovered([1]) = store.load() else { return XCTFail() }
        XCTAssertEqual(try Data(contentsOf: store.damagedURL), data)
        try Data("junk".utf8).write(to: store.backupURL)
        guard case .damaged = store.load() else { return XCTFail() }
    }

    func testSavingOverADamagedFileKeepsTheGoodBackup() throws {
        try store.save([1]); try store.save([2])
        try Data("junk".utf8).write(to: url)
        try store.save([3])
        try Data("junk".utf8).write(to: url)
        guard case .recovered([1]) = store.load() else { return XCTFail() }
    }

    func testFailedWritesLeaveTheOldFile() throws {
        try store.save([1])
        for left in 0..<2 {
            files.writesLeft = left
            XCTAssertThrowsError(try store.save([2]))
            guard case .loaded([1]) = store.load() else { return XCTFail() }
        }
        files.writesLeft = nil; files.failRenames = true
        XCTAssertThrowsError(try store.save([2]))
        guard case .loaded([1]) = store.load() else { return XCTFail() }
    }

    func testALockedPhoneIsNotDamage() throws {
        try store.save([1])
        files.locked = true
        guard case .locked = store.load() else { return XCTFail() }
        XCTAssertFalse(files.exists(store.damagedURL))
    }

    func testMigrationAndNewerVersions() throws {
        try store.save([1, 2])
        let newer = FileStore<[Int]>(url: url, version: 2, migrations: [1: { ($0 as! [Int]).map { $0 * 10 } }], files: files)
        guard case .loaded([10, 20]) = newer.load() else { return XCTFail() }
        try newer.save([5])
        XCTAssertThrowsError(try store.decode(Data(contentsOf: url)))
    }
}
