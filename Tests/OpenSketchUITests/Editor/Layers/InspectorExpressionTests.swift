import Testing
@testable import OpenSketchUI

struct InspectorExpressionTests {
    private func value(_ text: String, separator: String = ".") -> Double? {
        InspectorExpression.evaluate(text, current: 80, percentBase: 300,
                                     variables: ["x": -20, "y": 15, "w": 80, "h": 40],
                                     decimalSeparator: separator)
    }

    @Test func precedenceGroupingAndCoordinates() {
        #expect(value("2 + 6 * 3 - 8 / 4") == 18)
        #expect(value("((W + h) / 2) - x + Y") == 95)
        #expect(value("100 / 2 / 5 - 7 - 2") == 1)
        #expect(value("-(w - 2 * -h)") == -160)
        #expect(value("=+10") == 10)
        #expect(value("-10") == -10)
    }

    @Test func relativeEditsUseTheOriginalValue() {
        #expect(value("+10") == 90)
        #expect(value("+= 2 * (3 + 1)") == 88)
        #expect(value("-=10") == 70)
        #expect(value("*2") == 160)
        #expect(value("*=2+1") == 240)
        #expect(value("/2") == 40)
        #expect(value("/= (h/10)") == 20)
    }

    @Test func percentagesDistinguishContainerCurrentAndFactor() {
        #expect(value("50% - 12") == 138)
        #expect(value("(20 + 5)%") == 75)
        #expect(value("100%") == 300)
        #expect(value("+10%") == 88)
        #expect(value("-=25%") == 60)
        #expect(value("*=125%") == 100)
        #expect(value("w * 50%") == 40)
        #expect(value("200 / 50%") == 400)
        #expect(value("w * (50% + 25%)") == 60)
    }

    @Test func localizedAndPastedMath() {
        #expect(value("1,5 × 4 − .5", separator: ",") == 5.5)
        #expect(value("（１２＋８）÷ ４") == 5)
        #expect(value("＋＝１０％") == 88)
        #expect(value("－２．５＊２＋１０／２") == 0)
        #expect(value("2.5e-1 + .5E+2") == 50.25)
    }

    @Test func malformedOrUnboundedInputNeverCommitsAPrefix() {
        for text in ["", " ", "+", "/", ".", "1,5", "1 2", "2w", "xy", "3(4)", "5+-",
                     "50%%", "1.2.3", "1e", "7e+", "7e309", "1e300 * 1e10", "1/0", "0/(w-80)",
                     "2**4", "1//3", "==2", "NaN", "inf", "sin(90)", "w; print(1)", "()", "(2", "2)",
                     String(repeating: "(", count: 100) + "1" + String(repeating: ")", count: 100),
                     String(repeating: "1+", count: 1024) + "1"] {
            #expect(value(text) == nil)
        }
        #expect(InspectorExpression.evaluate("w", current: 1, percentBase: 1, variables: ["w": .infinity]) == nil)
        #expect(InspectorExpression.evaluate("x", current: 1, percentBase: 1, variables: [:]) == nil)
    }
}
