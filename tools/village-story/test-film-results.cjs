const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const script = fs.readFileSync(path.join(__dirname, '../../Dependencies/CastBrowser/Sources/CastBrowserFeature/FilmSearchResults.js'), 'utf8');
function card(title, url, year, image = true, visible = true) {
  return {href:url, textContent:title+' '+year, getClientRects:()=>visible?[{}]:[],
    getAttribute:()=>title, querySelector:s=>s==='img' ? (image?{alt:title,src:'https://images.example/poster.jpg'}:null) : null};
}
function run(host, cards, query = 'Dune') {
  return JSON.parse(vm.runInNewContext('(function(){'+script+'})()', {
    URL, query, expectedHost:'cinejoy.pk',
    location:{hostname:host,href:'https://'+host+'/search/Dune',origin:'https://'+host},
    document:{querySelectorAll:()=>cards}
  }));
}
const cards = [
  card('Dune','https://cinejoy.pk/movie/1','1984'),
  card('Dune','https://cinejoy.pk/movie/2','2021'),
  card('Dune','https://cinejoy.pk/movie/2','2021'),
  card('Dune','https://ads.example/movie/3','2026'),
  card('Dune','https://cinejoy.pk/login','2026'),
  card('Alien','https://cinejoy.pk/movie/4','1979'),
  card('Dune','https://cinejoy.pk/movie/5','2026',true,false)
];
assert.deepEqual(run('cinejoy.pk',cards).map(r=>r.year),['1984','2021']);
assert.deepEqual(run('other.example',cards),[]);
assert.deepEqual(run('cinejoy.pk',[card('Dune','javascript:alert(1)','2026')]),[]);
assert.deepEqual(run('cinejoy.pk',[card('Duneland','https://cinejoy.pk/movie/6','2026')]),[]);
assert.deepEqual(run('cinejoy.pk',[card('1917','https://cinejoy.pk/movie/7','2019')], '1917').map(r=>r.year), ['2019']);
assert.deepEqual(run('cinejoy.pk',[card('Wonder Woman 1984','https://cinejoy.pk/movie/8','2020')], 'Wonder Woman').map(r=>r.year), ['2020']);
console.log('Film cards: remakes preserved, duplicates/external/hidden/login links excluded.');
