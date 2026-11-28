/* Only bundled Ink stories run here. No host/network functions are exposed. */
var FadedVillageStory = (function() {
 var story = null;
 function read() {
  var lines=[], tags=[], count=0;
  while(story.canContinue) {
   if (++count > 64) throw new Error("Story beat exceeds its limit");
   var line=story.Continue().trim();
   if(line) lines.push(line);
   tags=tags.concat(story.currentTags || []);
  }
  return {text:lines.join("\n\n"), tags:tags,
   choices:story.currentChoices.map(function(c){return {index:c.index,text:c.text};}),
   state:story.state.ToJson()};
 }
 return {
  start:function(json,names) {
   story=new inkjs.Story(json);
   names.forEach(function(name,index){story.variablesState.$("agent"+index,name);});
   return JSON.stringify(read());
  },
  resume:function(json,state) {
   story=new inkjs.Story(json); story.state.LoadJson(state);
   return true;
  },
  choose:function(index) {
   if(!story || !Number.isInteger(index) || !story.currentChoices.some(function(c){return c.index===index;}))
    throw new Error("Choice no longer exists");
   story.ChooseChoiceIndex(index);return JSON.stringify(read());
  }
 };
})();
