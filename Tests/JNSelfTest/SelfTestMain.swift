import Foundation
import JNTestSuite

@main
struct SelfTestMain {
    static func main() async {
        let failures = await JNTestRunner.runAll()
        exit(failures == 0 ? 0 : 1)
    }
}
