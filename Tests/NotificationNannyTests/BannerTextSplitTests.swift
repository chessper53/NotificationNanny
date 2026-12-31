import Testing
@testable import NotificationNannyCore

@Suite("Banner text split")
struct BannerTextSplitTests {

    @Test func severalLines_firstIsTheTitle() {
        let (title, body) = BannerTextSplit.heuristic("Lunch\nSee you at noon\nBring cake")
        #expect(title == "Lunch")
        #expect(body == "See you at noon\nBring cake")
    }

    @Test func emptyLines_areSkipped() {
        let (title, body) = BannerTextSplit.heuristic("\nLunch\n\nSee you at noon")
        #expect(title == "Lunch")
        #expect(body == "See you at noon")
    }

    @Test func oneLine_splitsAtTheLastComma() {
        let (title, body) = BannerTextSplit.heuristic("Jane Doe, Lunch, see you at noon")
        #expect(title == "Jane Doe, Lunch")
        #expect(body == "see you at noon")
    }

    @Test func oneLineWithoutComma_isAllTitle() {
        let (title, body) = BannerTextSplit.heuristic("Backup finished")
        #expect(title == "Backup finished")
        #expect(body == "")
    }

    @Test func commaWithoutSpace_doesNotSplit() {
        let (title, body) = BannerTextSplit.heuristic("1,5 GB copied")
        #expect(title == "1,5 GB copied")
        #expect(body == "")
    }

    @Test func emptyText_staysEmpty() {
        let (title, body) = BannerTextSplit.heuristic("")
        #expect(title == "")
        #expect(body == "")
    }
}
