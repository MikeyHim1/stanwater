// Enquiry logger. Setup:
// 1) Create a Google Sheet (keep it private). 2) Extensions > Apps Script, paste this file.
// 3) Deploy > New deployment > Web app > Execute as: Me, Who has access: Anyone.
// 4) Copy the web-app URL into SHEET_URL in script.js.
var HEADERS = ["time","name","phone","zone","landmark","q20","q10","q5","bowser_litres","event","date","notes","lang","source"];
function doPost(e) {
  try {
    var d = JSON.parse(e.postData.contents);
    var sh = SpreadsheetApp.getActiveSpreadsheet().getSheets()[0];
    if (sh.getLastRow() === 0) sh.appendRow(HEADERS);
    var row = HEADERS.map(function (h) {
      var v = d[h]; v = (v == null ? "" : String(v)).slice(0, 300);
      return /^[=+\-@]/.test(v) ? "'" + v : v;   // stops spreadsheet formula injection
    });
    sh.appendRow(row);
  } catch (err) {}
  return ContentService.createTextOutput("ok");
}
