// Read only visible, same-site film cards. Never click links or evaluate site data.
if (location.hostname.replace(/^www\./, '').toLowerCase() !== expectedHost) return '[]';
const normalize = value => String(value || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
const words = normalize(query).split(' ').filter(Boolean);
if (!words.length) return '[]';
const results = [], seen = new Set();
for (const link of document.querySelectorAll('a[href]')) {
  if (!link.getClientRects().length) continue;
  let url;
  try { url = new URL(link.href, location.href); } catch { continue; }
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || url.origin !== location.origin || url.pathname === '/' || /\/(search|login|signup|privacy|terms)(\/|$)/i.test(url.pathname)) continue;
  const img = link.querySelector('img');
  const titleNode = link.querySelector('[class*="title"],h2,h3,h4');
  const title = String(titleNode?.textContent || link.getAttribute('title') || img?.alt || link.textContent || '').trim().replace(/\s+/g, ' ').slice(0, 250);
  if (!words.every(word => normalize(title).includes(word)) || seen.has(url.href)) continue;
  // A film card must carry a poster or link to a recognizable media route.
  if (!img && !/\/(movie|movies|tv|watch|film|series|title)(\/|\?|$)/i.test(url.pathname)) continue;
  let poster = null;
  try { const p = new URL(img?.currentSrc || img?.src || '', location.href); if (img && ['http:', 'https:'].includes(p.protocol) && !p.username && !p.password) poster = p.href; } catch {}
  const year = String(link.textContent || '').match(/\b(?:19|20)\d{2}\b/)?.[0] || null;
  seen.add(url.href); results.push({title, url: url.href, poster, year});
  if (results.length >= 30) break;
}
return JSON.stringify(results);
