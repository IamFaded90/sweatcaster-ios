return (function(query, expectedHost) {
 const host = location.hostname.toLowerCase().replace(/^www\./, "");
 if(host !== expectedHost) return "different-site";
 const visible = e => !!(e.getClientRects().length && !e.disabled && ["", "text", "search"].includes(e.type));
 const candidates = Array.from(document.querySelectorAll('input[type="search"],input[name="q"],input[name="s"],input[name="query"],input[name="search"],input[name="keyword"],input[placeholder]'));
 const input = candidates.filter(visible).find(e => e.type === "search" || /^(q|s|query|keyword|search)$/i.test(e.name) || /search|søg|find.*(?:film|movie|show)/i.test([e.name,e.placeholder,e.getAttribute("aria-label")].join(" ")));
 if(!input) return "waiting";
 const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,"value").set;
 setter.call(input,query);
 input.dispatchEvent(new Event("input",{bubbles:true}));
 input.dispatchEvent(new Event("change",{bubbles:true}));
 const form = input.form;
 if(form && (form.method || "get").toLowerCase() === "get" && new URL(form.action || location.href,location.href).origin === location.origin) {
   form.target = "_self";
   HTMLFormElement.prototype.requestSubmit.call(form);
   return "submitted";
 }
 input.focus();
 input.dispatchEvent(new KeyboardEvent("keydown",{key:"Enter",code:"Enter",bubbles:true}));
 input.dispatchEvent(new KeyboardEvent("keyup",{key:"Enter",code:"Enter",bubbles:true}));
 return "filled";
})(query,expectedHost);

