// @ts-check
/* Stanleys Aqua Fresh: enquiry form, language toggle, reveal animations, analytics hooks. */

// ===== CONFIG =====
var WHATSAPP_NUMBER = "254721796973"; // international format, no "+". Confirm this number has WhatsApp.
var SHEET_URL = "https://script.google.com/macros/s/AKfycbzRJtT2oU1QdGv2wtjZs20HktIjTclOEFzk3x2_gd31i5na7CrbkdbTfP2G5VBfBa_n/exec";                   // Google Apps Script web-app URL (see apps-script.gs). Empty = no logging.
// ==================

/** @type {Record<string, Record<string, string>>} */
var T = {
 en:{h1:"Clean water, delivered to your door.",lead:"Tell us how much water you need. We reply on WhatsApp,SMS and Calls with a quote, usually within minutes in the daytime.",
  cta1:"Get a quote",s1:"Send your enquiry below. It takes a minute.",s2:"We reply on WhatsApp with the price and delivery fee.",s3:"You approve and pay by M-Pesa Till. We deliver.",
  fh:"Get a quote",fsub:"No payment now. Prices come with your quote.",need:"What do you need?",jugs:"number of jugs",bowser:"Bowser load",litres:"total litres",
  event:"Event water or other sizes (optional)",next:"Next",back:"Back",name:"Your name",phone:"Phone number",zone:"Area",pick:"Choose your area",
  landmark:"Estate, gate or nearby landmark",date:"Preferred delivery day (optional)",notes:"Anything else? (optional)",
  consent:"I agree that Stanleys Aqua Fresh may use my name, phone number and location only to quote and deliver my order.",priv:"Privacy notice",
  send:"Send enquiry on WhatsApp",note:"This opens WhatsApp with your details filled in. Press send there to finish.",
  stepA:"1 of 2",stepB:"2 of 2",lang:"Kiswahili",
  eName:"Enter your name.",ePhone:"Enter a valid Kenyan phone number, like 0712 345 678.",eZone:"Choose your area.",eLand:"Add your estate, gate or landmark.",
  eNeed:"Tell us what you need: jugs, bowser litres, event water or other sizes.",eCons:"Please tick the consent box to continue."},
 sw:{h1:"Maji safi, hadi lango lako.",lead:"Tuambie unahitaji maji kiasi gani. Tunajibu kwa WhatsApp,SMS na Simu na bei, kwa kawaida ndani ya dakika chache mchana.",
  cta1:"Pata bei",s1:"Tuma ombi lako hapa chini. Inachukua dakika moja.",s2:"Tunakujibu kwa WhatsApp na bei na gharama ya kuleta.",s3:"Unakubali na kulipa kwa M-Pesa Till. Tunaleta maji.",
  fh:"Pata bei",fsub:"Hakuna malipo sasa. Bei inakuja na jibu letu.",need:"Unahitaji nini?",jugs:"idadi ya madumu",bowser:"Lori la maji",litres:"jumla ya lita",
  event:"Maji ya hafla au saizi nyingine (si lazima)",next:"Endelea",back:"Rudi",name:"Jina lako",phone:"Namba ya simu",zone:"Eneo",pick:"Chagua eneo lako",
  landmark:"Mtaa, lango au alama ya karibu",date:"Siku ya kuletewa (si lazima)",notes:"Kingine? (si lazima)",
  consent:"Nakubali Stanleys Aqua Fresh itumie jina, namba ya simu na eneo langu kwa kutoa bei na kuleta oda yangu tu.",priv:"Taarifa ya faragha",
  send:"Tuma ombi kwa WhatsApp",note:"Hii inafungua WhatsApp na maelezo yako. Bonyeza tuma huko kukamilisha.",
  stepA:"Hatua 1 kati ya 2",stepB:"Hatua 2 kati ya 2",lang:"English",
  eName:"Weka jina lako.",ePhone:"Weka namba sahihi ya simu, mfano 0712 345 678.",eZone:"Chagua eneo lako.",eLand:"Weka mtaa, lango au alama ya karibu.",
  eNeed:"Tuambie unahitaji nini: madumu, lita za lori, maji ya hafla au saizi nyingine.",eCons:"Tafadhali weka tiki kwenye idhini ili kuendelea."}
};
var lang = "en";
var panel = 1;

/** @param {string} id @returns {any} */
function $(id) { return document.getElementById(id); }

/** Privacy-friendly analytics hook: works if Plausible (or similar) is added to index.html. @param {string} name @param {Record<string,any>=} props */
function track(name, props) {
  try {
    var w = /** @type {any} */ (window);
    if (w.umami && w.umami.track) w.umami.track(name, props || {});
    else if (w.plausible) w.plausible(name, { props: props || {} });
  } catch (e) { /* ignore */ }
}

/** @param {number} n */
function setPanel(n) {
  panel = n;
  document.querySelectorAll("[data-panel]").forEach(function (p) {
    /** @type {HTMLElement} */ (p).hidden = p.getAttribute("data-panel") !== String(n);
  });
  $("plabel").textContent = T[lang][n === 1 ? "stepA" : "stepB"];
  $("b2").className = "h-1.5 rounded-full " + (n === 2 ? "bg-aqua" : "bg-edge dark:bg-line");
}

function apply() {
  document.documentElement.lang = lang;
  document.querySelectorAll("[data-i]").forEach(function (el) {
    var k = el.getAttribute("data-i") || "";
    if (T[lang][k] !== undefined && !el.children.length) el.textContent = T[lang][k];
  });
  $("lang").textContent = T[lang].lang;
  setPanel(panel);
}

$("lang").addEventListener("click", function () {
  lang = lang === "en" ? "sw" : "en";
  try { localStorage.setItem("sa_lang", lang); } catch (e) { /* storage may be blocked */ }
  apply();
});
try { var saved = localStorage.getItem("sa_lang"); if (saved === "sw" || saved === "en") lang = saved; } catch (e) { /* ignore */ }

// Keep every WhatsApp link in sync with the single constant above.
document.querySelectorAll("a[data-wa]").forEach(function (a) { a.setAttribute("href", "https://wa.me/" + WHATSAPP_NUMBER); });
document.querySelectorAll("[data-track]").forEach(function (a) {
  a.addEventListener("click", function () { track(a.getAttribute("data-track") || "click"); });
});

/** @param {string} p @returns {string|null} */
function normPhone(p) {
  var d = (p || "").replace(/[^\d+]/g, "");
  if (d.indexOf("+254") === 0) d = d.slice(1);
  else if (d.indexOf("0") === 0) d = "254" + d.slice(1);
  else if (/^[17]\d{8}$/.test(d)) d = "254" + d;
  return /^254[17]\d{8}$/.test(d) ? "+" + d : null;
}
/** @param {string} id @returns {number} */
function n(id) { var v = parseInt($(id).value, 10); return isNaN(v) || v < 0 ? 0 : v; }
/** @param {string} errId @param {string} msg @param {string} focusId */
function fail(errId, msg, focusId) { $(errId).textContent = msg; var el = $(focusId); if (el) el.focus(); }

// +/- steppers
document.querySelectorAll("[data-step]").forEach(function (b) {
  b.addEventListener("click", function () {
    var i = $(/** @type {string} */ (b.getAttribute("data-target")));
    var inc = i.id === "qb" ? 500 : 1;
    var v = (parseInt(i.value, 10) || 0) + Number(b.getAttribute("data-step")) * inc;
    i.value = v > 0 ? String(v) : "";
  });
});

// "Order for <area>" buttons
document.querySelectorAll("[data-zone]").forEach(function (b) {
  b.addEventListener("click", function () {
    $("zone").value = b.getAttribute("data-zone");
    track("area_click", { area: b.getAttribute("data-zone") });
    var reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    $("quote").scrollIntoView({ behavior: reduce ? "auto" : "smooth", block: "start" });
  });
});

var started = false;
$("quote").addEventListener("focusin", function () { if (!started) { started = true; track("form_start"); } });

function goNext() {
  $("err1").textContent = "";
  if (!(n("q20") || n("q10") || n("q5") || n("qb") || $("event").value.trim())) return fail("err1", T[lang].eNeed, "q20");
  track("step1_next");
  setPanel(2);
  $("name").focus();
}
$("next").addEventListener("click", goNext);
$("back").addEventListener("click", function () { setPanel(1); });

$("quote").addEventListener("submit", function (/** @type {Event} */ e) {
  e.preventDefault();
  if (panel === 1) return goNext(); // Enter key on step 1
  var t = T[lang];
  $("err2").textContent = "";
  if ($("website").value) return; // honeypot: bots fill this
  var name = $("name").value.trim(), phone = normPhone($("phone").value), zone = $("zone").value, land = $("landmark").value.trim();
  if (!name) return fail("err2", t.eName, "name");
  if (!phone) return fail("err2", t.ePhone, "phone");
  if (!zone) return fail("err2", t.eZone, "zone");
  if (!land) return fail("err2", t.eLand, "landmark");
  if (!$("consent").checked) return fail("err2", t.eCons, "consent");

  var q20 = n("q20"), q10 = n("q10"), q5 = n("q5"), qb = n("qb"), ev = $("event").value.trim();
  var notes = $("notes").value.trim(), date = $("date").value;
  var lines = ["Hello Stanleys Aqua Fresh, I would like a quote.", "", "Name: " + name, "Phone: " + phone, "Area: " + zone, "Location: " + land, "Order:"];
  if (q20) lines.push("- 20L refill x " + q20);
  if (q10) lines.push("- 10L refill x " + q10);
  if (q5) lines.push("- 5L refill x " + q5);
  if (qb) lines.push("- Bowser: " + qb + " litres");
  if (ev) lines.push("- Event / other: " + ev);
  if (date) lines.push("Preferred day: " + date);
  if (notes) lines.push("Notes: " + notes);
  lines.push("", "(Sent from the website, language: " + lang + ")");

  var rec = { time: new Date().toISOString(), name: name, phone: phone, zone: zone, landmark: land, q20: q20, q10: q10, q5: q5,
              bowser_litres: qb, event: ev, date: date, notes: notes, lang: lang, source: new URLSearchParams(location.search).get("utm_source") || "" };
  if (SHEET_URL) { try { fetch(SHEET_URL, { method: "POST", mode: "no-cors", keepalive: true, body: JSON.stringify(rec) }); } catch (x) { /* ignore */ } }
  track("submit", { area: zone });
  window.location.href = "https://wa.me/" + WHATSAPP_NUMBER + "?text=" + encodeURIComponent(lines.join("\n"));
});

// Scroll reveal (content stays visible if IntersectionObserver is missing)
var rv = document.querySelectorAll(".rv");
if ("IntersectionObserver" in window) {
  var io = new IntersectionObserver(function (entries) {
    entries.forEach(function (en) { if (en.isIntersecting) { en.target.classList.add("in"); io.unobserve(en.target); } });
  }, { threshold: 0.12 });
  rv.forEach(function (el) { io.observe(el); });
} else { rv.forEach(function (el) { el.classList.add("in"); }); }

apply();
