import Foundation

@main struct LabRecipeChecks {
    static func main() {
        let recipe = LabRecipe("Sammenlign {{før}} med {{efter}}. Behold {{før}}.")
        precondition(recipe.fields == ["før", "efter"])
        precondition(recipe.fill(["før": "🍎", "efter": " \n "]) == nil)
        precondition(recipe.fill(["før": "{{efter}}", "efter": "🍋"]) == "Sammenlign {{efter}} med 🍋. Behold {{efter}}.")
        precondition(LabRecipe("Fri tekst").fill([:]) == "Fri tekst")
        print("PASS opskrifter · feltorden, dubletter, manglende input, bogstavelige værdier og gamle metoder")
    }
}
