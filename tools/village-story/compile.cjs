const fs = require("fs");
const path = require("path");
const {Compiler, Story} = require("./ink-full.cjs");
const dir = path.resolve(__dirname, "../../App/Assets/Village/story");
for (const name of fs.readdirSync(__dirname).filter(n => n.endsWith(".ink"))) {
 const source = fs.readFileSync(path.join(__dirname,name), "utf8");
 const compiled = new Compiler(source).Compile();
 fs.writeFileSync(path.join(dir,name.replace(/\.ink$/, ".json")), compiled.ToJson()+"\n");
 const restored = new Story(compiled.ToJson());
 console.log(name + ": compiled, " + restored.Continue().trim().slice(0,80));
}
