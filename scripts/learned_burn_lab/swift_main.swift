// Runs the app's own LearnedBurnEngine on rows from stdin: rest,act,intake,digestion,pounds ("nan" = missing).
// Prints the estimate for the morning after each row, so the Python copy can be checked against it.
import Foundation
#if TEST
let body = LearnedBurnEngine.Body(heightInches: 69, age: 22, isMale: true)
func estimate(_ days: [LearnedBurnEngine.Day]) -> LearnedBurnEngine.Estimate? { LearnedBurnEngine.estimate(for: "", from: days, body: body) }
#else
func estimate(_ days: [LearnedBurnEngine.Day]) -> LearnedBurnEngine.Estimate? { LearnedBurnEngine.estimate(for: "", from: days) }
#endif
var days: [LearnedBurnEngine.Day] = []
while let line = readLine() {
    let v = line.split(separator: ",").map { Double($0) ?? .nan }
    var day = LearnedBurnEngine.Day()
    if !v[0].isNaN { day.measured = (Int(v[0]), Int(v[1])) }
    if !v[2].isNaN { day.intake = Int(v[2]) }
    day.digestion = v[3]
    if !v[4].isNaN { day.pounds = v[4] }
    days.append(day)
    if let e = estimate(days) { print(e.base, e.averageBurn, e.margin) } else { print("nan nan nan") }
}
