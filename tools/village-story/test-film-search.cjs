// Exercises the shipped WK script's DOM interactions without fetching user pages.
const fs = require("fs"), assert = require("node:assert/strict");
const code = fs.readFileSync(require("node:path").join(__dirname,
 "../../Dependencies/CastBrowser/Sources/CastBrowserFeature/FilmSiteSearch.js"), "utf8");
function fixture({host="example.com", name="q", type="text", hidden=false, form=null}={}) {
 const events=[]; let submitted=0;
 class Input {
   get value() { return this._value; } set value(v) { this._value=v; }
   getClientRects() { return hidden ? [] : [{}]; }
   getAttribute() { return ""; }
   dispatchEvent(e) { events.push(e.type); } focus() {}
 }
 class Form { requestSubmit() { submitted++; } }
 class Event { constructor(type) { this.type=type; } }
 const input=Object.assign(new Input(),{name,type,placeholder:"",form});
 const run=new Function("query","expectedHost","location","document",
   "HTMLInputElement","HTMLFormElement","Event","KeyboardEvent",code);
 const result=run('Amélie <script>not code</script>',"example.com",
   {hostname:host,href:"https://example.com/",origin:"https://example.com"},
   {querySelectorAll:()=>[input]},Input,Form,Event,Event);
 return {result,value:input.value,events,submitted};
}
let x=fixture({form:{method:"get",action:"https://example.com/search"}});
assert.equal(x.result,"submitted"); assert.equal(x.submitted,1);
assert.equal(x.value,'Amélie <script>not code</script>');
assert.deepEqual(x.events,["input","change"]);
x=fixture({form:{method:"post",action:"https://example.com/login"}});
assert.equal(x.result,"filled"); assert.equal(x.submitted,0);
x=fixture({form:{method:"get",action:"https://other.example/search"}});
assert.equal(x.submitted,0);
assert.equal(fixture({host:"other.example"}).result,"different-site");
assert.equal(fixture({hidden:true}).result,"waiting");
assert.equal(fixture({name:"password",type:"password"}).result,"waiting");
console.log("Film search DOM interaction checks passed.");
