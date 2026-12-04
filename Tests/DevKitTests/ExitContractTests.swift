import XCTest
import DevKitContract

final class ExitContractTests: XCTestCase {
    func test_theStatusesOfTheContract_areZeroOneAndTwo() {
        XCTAssertEqual(ExitContract.success, 0, "0 is success")
        XCTAssertEqual(ExitContract.finding, 1, "1 is a finding of a check")
        XCTAssertEqual(ExitContract.failure, 2, "2 is a failure: usage, configuration, environment or internal")
    }

    func test_resolve_passesTheStatusesOfTheContract() {
        for code: Int32 in [0, 1, 2] {
            XCTAssertEqual(ExitContract.resolve(exited: code), .status(code), "\(code) is a status of the contract")
        }
    }

    func test_resolve_passesAShellsSignalStatus() {
        for code: Int32 in [129, 130, 143, 159] {
            XCTAssertEqual(ExitContract.resolve(exited: code), .status(code), "\(code) is 128 + a signal of the system")
        }
    }

    func test_resolve_reportsEveryOtherStatusAsOutsideTheContract() {
        for code: Int32 in [3, 4, 22, 64, 70, 127, 128, 160, 255] {
            XCTAssertEqual(ExitContract.resolve(exited: code), .outsideContract(code),
                "\(code) is not a status of the contract")
        }
    }
}
