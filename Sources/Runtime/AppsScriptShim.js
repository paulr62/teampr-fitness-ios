// Apps Script services for running Code.gs on the phone (phone-only mode).
// The "spreadsheet" is a set of in-memory grids, loaded from and saved to the
// phone through __host. Everything else (dates, web requests, properties)
// is handed to native code through __host too, so this file also runs under
// Node for testing.

(function() {
  var c = {
    log: function() { __host.log(Array.prototype.join.call(arguments, ' ')); },
    warn: function() { __host.log('WARN ' + Array.prototype.join.call(arguments, ' ')); },
    error: function() { __host.log('ERROR ' + Array.prototype.join.call(arguments, ' ')); }
  };
  try { globalThis.console = c; } catch (e) {}
  if (typeof console === 'undefined' || console.log !== c.log) { try { this.console = c; } catch (e) {} }
})();

// ---------- store ----------

var __store = null;   // { sheets: { name: [[cell]] }, order: [names], meta: {} }
var __dirty = false;

function __revive(v) {
  if (v && typeof v === 'object' && v.$d !== undefined) return new Date(v.$d);
  return v;
}
function __encode(v) {
  if (v instanceof Date) return { $d: v.getTime() };
  return v;
}
function __copyCell(v) {
  if (v instanceof Date) return new Date(v.getTime());
  if (v === null || v === undefined) return '';
  return v;
}

function __loadStore() {
  if (__store) return;
  var text = __host.load();
  var raw = text ? JSON.parse(text) : null;
  __store = { sheets: {}, order: [], meta: {} };
  if (raw && raw.sheets) {
    __store.order = raw.order || Object.keys(raw.sheets);
    __store.meta = raw.meta || {};
    Object.keys(raw.sheets).forEach(function(name) {
      __store.sheets[name] = raw.sheets[name].map(function(row) { return row.map(__revive); });
      if (__store.order.indexOf(name) < 0) __store.order.push(name);
    });
  }
}

function __exportStore() {
  __loadStore();
  var out = { sheets: {}, order: __store.order, meta: __store.meta, format: 'pr-fitness-phone-store', version: 1 };
  __store.order.forEach(function(name) {
    out.sheets[name] = __store.sheets[name].map(function(row) { return row.map(__encode); });
  });
  return JSON.stringify(out);
}

function __saveStore() {
  if (!__dirty) return;
  __host.save(__exportStore());
  __dirty = false;
}

// Replaces everything (restore from backup or import of the Google Sheet).
function __replaceStore(json) {
  __store = null;
  __host.save(json);
  __loadStore();
  __dirty = false;
  return true;
}

// ---------- A1 notation ----------

function __colNumber(letters) {
  var n = 0;
  for (var i = 0; i < letters.length; i++) n = n * 26 + (letters.charCodeAt(i) - 64);
  return n;
}
function __parseA1(a1, sheet) {
  var parts = String(a1).toUpperCase().split(':');
  function cell(s) {
    var m = s.match(/^([A-Z]+)?(\d+)?$/);
    if (!m) throw new Error('Bad range: ' + a1);
    return { c: m[1] ? __colNumber(m[1]) : null, r: m[2] ? Number(m[2]) : null };
  }
  var a = cell(parts[0]);
  var b = parts.length > 1 ? cell(parts[1]) : a;
  var r1 = a.r || 1, c1 = a.c || 1;
  var r2 = b.r || Math.max(sheet.getLastRow(), r1);
  var c2 = b.c || Math.max(sheet.getLastColumn(), c1);
  return [r1, c1, r2 - r1 + 1, c2 - c1 + 1];
}

// ---------- Range ----------

function Range_(sheet, r, c, nr, nc) {
  this.sheet = sheet; this.r = r; this.c = c; this.nr = nr || 1; this.nc = nc || 1;
}
Range_.prototype.getValues = function() {
  var g = this.sheet._grid(), out = [];
  for (var i = 0; i < this.nr; i++) {
    var src = g[this.r - 1 + i] || [], row = [];
    for (var j = 0; j < this.nc; j++) row.push(__copyCell(src[this.c - 1 + j]));
    out.push(row);
  }
  return out;
};
Range_.prototype.getDisplayValues = function() {
  return this.getValues().map(function(r) { return r.map(function(v) { return v instanceof Date ? Utilities.formatDate(v, Session.getScriptTimeZone(), 'dd/MM/yyyy') : String(v); }); });
};
Range_.prototype.getValue = function() { return this.getValues()[0][0]; };
Range_.prototype.setValues = function(values) {
  if (!values || values.length !== this.nr) throw new Error('The number of rows in the data does not match the range (' + (values ? values.length : 0) + ' vs ' + this.nr + ').');
  var g = this.sheet._grid();
  for (var i = 0; i < values.length; i++) {
    if (values[i].length !== this.nc) throw new Error('The number of columns in the data does not match the range (' + values[i].length + ' vs ' + this.nc + ').');
    var ri = this.r - 1 + i;
    while (g.length <= ri) g.push([]);
    for (var j = 0; j < values[i].length; j++) {
      var cj = this.c - 1 + j;
      while (g[ri].length <= cj) g[ri].push('');
      g[ri][cj] = __copyCell(values[i][j]);
    }
  }
  __dirty = true;
  return this;
};
Range_.prototype.setValue = function(v) {
  var row = []; for (var j = 0; j < this.nc; j++) row.push(v);
  var vals = []; for (var i = 0; i < this.nr; i++) vals.push(row.slice());
  return this.setValues(vals);
};
Range_.prototype.clearContent = function() { return this.setValue(''); };
Range_.prototype.clear = Range_.prototype.clearContent;
Range_.prototype.getRow = function() { return this.r; };
Range_.prototype.getColumn = function() { return this.c; };
Range_.prototype.getNumRows = function() { return this.nr; };
Range_.prototype.getNumColumns = function() { return this.nc; };
Range_.prototype.getLastRow = function() { return this.r + this.nr - 1; };
['setNumberFormat', 'setFontWeight', 'setBackground', 'setFontColor', 'setHorizontalAlignment', 'setWrap', 'setNote']
  .forEach(function(k) { Range_.prototype[k] = function() { return this; }; });

// ---------- Sheet ----------

function Sheet_(name) { this.name = name; }
Sheet_.prototype._grid = function() { return __store.sheets[this.name]; };
Sheet_.prototype.getName = function() { return this.name; };
Sheet_.prototype.setName = function(n) {
  __store.sheets[n] = __store.sheets[this.name]; delete __store.sheets[this.name];
  __store.order[__store.order.indexOf(this.name)] = n; this.name = n; __dirty = true; return this;
};
Sheet_.prototype.getLastRow = function() {
  var g = this._grid();
  for (var i = g.length - 1; i >= 0; i--) {
    for (var j = 0; j < g[i].length; j++) if (g[i][j] !== '' && g[i][j] !== null && g[i][j] !== undefined) return i + 1;
  }
  return 0;
};
Sheet_.prototype.getLastColumn = function() {
  var g = this._grid(), max = 0;
  for (var i = 0; i < g.length; i++) {
    for (var j = g[i].length - 1; j >= 0; j--) {
      if (g[i][j] !== '' && g[i][j] !== null && g[i][j] !== undefined) { if (j + 1 > max) max = j + 1; break; }
    }
  }
  return max;
};
Sheet_.prototype.getMaxRows = function() { return Math.max(1000, this._grid().length); };
Sheet_.prototype.getMaxColumns = function() { return Math.max(26, this.getLastColumn()); };
Sheet_.prototype.getRange = function(a, b, c, d) {
  if (typeof a === 'string') {
    var p = __parseA1(a, this);
    return new Range_(this, p[0], p[1], p[2], p[3]);
  }
  return new Range_(this, a, b, c || 1, d || 1);
};
Sheet_.prototype.getDataRange = function() {
  return new Range_(this, 1, 1, Math.max(1, this.getLastRow()), Math.max(1, this.getLastColumn()));
};
Sheet_.prototype.appendRow = function(values) {
  var g = this._grid(), at = this.getLastRow();
  g.length = at; // drop trailing blank rows
  g.push(values.map(__copyCell));
  __dirty = true;
  return this;
};
Sheet_.prototype.deleteRow = function(n) {
  var g = this._grid();
  if (n >= 1 && n <= g.length) { g.splice(n - 1, 1); __dirty = true; }
  return this;
};
Sheet_.prototype.deleteRows = function(n, count) {
  var g = this._grid();
  if (n >= 1) { g.splice(n - 1, count || 1); __dirty = true; }
  return this;
};
Sheet_.prototype.insertRowAfter = function(n) { this._grid().splice(n, 0, []); __dirty = true; return this; };
Sheet_.prototype.insertRowBefore = function(n) { this._grid().splice(n - 1, 0, []); __dirty = true; return this; };
Sheet_.prototype.clear = function() { __store.sheets[this.name] = []; __dirty = true; return this; };
Sheet_.prototype.clearContents = Sheet_.prototype.clear;
['setFrozenRows', 'setFrozenColumns', 'autoResizeColumns', 'setColumnWidth', 'hideSheet', 'showSheet', 'activate']
  .forEach(function(k) { Sheet_.prototype[k] = function() { return this; }; });

// ---------- Spreadsheet ----------

var __spreadsheet = {
  getSheetByName: function(name) {
    __loadStore();
    return __store.sheets[name] ? new Sheet_(name) : null;
  },
  insertSheet: function(name) {
    __loadStore();
    if (__store.sheets[name]) throw new Error('A sheet with the name "' + name + '" already exists.');
    __store.sheets[name] = []; __store.order.push(name); __dirty = true;
    return new Sheet_(name);
  },
  getSheets: function() { __loadStore(); return __store.order.map(function(n) { return new Sheet_(n); }); },
  getName: function() { return 'MyFitnessApp_Database'; },
  getId: function() { return 'phone'; },
  getUrl: function() { return ''; },
  getSpreadsheetTimeZone: function() { return __host.timeZone(); }
};
var SpreadsheetApp = { getActiveSpreadsheet: function() { return __spreadsheet; }, getActive: function() { return __spreadsheet; }, flush: function() {} };

// ---------- other services ----------

var Session = {
  getScriptTimeZone: function() { return __host.timeZone(); },
  getActiveUser: function() { return { getEmail: function() { return ''; } }; }
};

var Utilities = {
  DigestAlgorithm: { MD5: 'MD5' },
  Charset: { UTF_8: 'UTF-8' },
  formatDate: function(date, tz, fmt) { return __host.formatDate(new Date(date).getTime(), String(tz), String(fmt)); },
  parseDate: function(text, tz, fmt) {
    var ms = __host.parseDate(String(text), String(tz), String(fmt));
    if (ms === null || ms === undefined || isNaN(ms)) throw new Error('Unparseable date: ' + text);
    return new Date(ms);
  },
  getUuid: function() { return __host.uuid(); },
  sleep: function(ms) { __host.sleep(ms); },
  computeDigest: function(alg, text) {
    var hex = __host.md5(String(text)), out = [];
    for (var i = 0; i < hex.length; i += 2) { var b = parseInt(hex.substr(i, 2), 16); out.push(b > 127 ? b - 256 : b); }
    return out;
  }
};

var __cache = {};
var CacheService = {
  getScriptCache: function() {
    return {
      get: function(k) { var e = __cache[k]; return e && e.until > Date.now() ? e.v : null; },
      put: function(k, v, secs) { __cache[k] = { v: String(v), until: Date.now() + (secs || 600) * 1000 }; },
      remove: function(k) { delete __cache[k]; }
    };
  }
};
CacheService.getUserCache = CacheService.getScriptCache;

var __props = {
  getProperty: function(k) { var v = __host.getProp(String(k)); return v === undefined || v === '' ? null : v; },
  setProperty: function(k, v) { __host.setProp(String(k), String(v)); return __props; },
  deleteProperty: function(k) { __host.setProp(String(k), ''); return __props; },
  getProperties: function() { return {}; }
};
var PropertiesService = {
  getScriptProperties: function() { return __props; },
  getUserProperties: function() { return __props; },
  getDocumentProperties: function() { return __props; }
};

var __lock = { waitLock: function() {}, tryLock: function() { return true; }, releaseLock: function() {}, hasLock: function() { return true; } };
var LockService = {
  getDocumentLock: function() { return __lock; },
  getScriptLock: function() { return __lock; },
  getUserLock: function() { return __lock; }
};

var UrlFetchApp = {
  fetch: function(url, opts) {
    opts = opts || {};
    var payload = opts.payload;
    var contentType = opts.contentType;
    if (payload && typeof payload === 'object') {
      payload = Object.keys(payload).map(function(k) { return encodeURIComponent(k) + '=' + encodeURIComponent(payload[k]); }).join('&');
      contentType = contentType || 'application/x-www-form-urlencoded';
    }
    var req = {
      method: String(opts.method || (payload ? 'post' : 'get')).toUpperCase(),
      headers: opts.headers || {},
      contentType: contentType || null,
      payload: payload === undefined || payload === null ? null : String(payload),
      followRedirects: opts.followRedirects !== false
    };
    var res = JSON.parse(__host.fetch(String(url), JSON.stringify(req)));
    if (res.error) throw new Error(res.error);
    if (!opts.muteHttpExceptions && res.code >= 400) {
      throw new Error('Request failed for ' + url + ' returned code ' + res.code + '. Truncated server response: ' + String(res.text).substring(0, 200));
    }
    return {
      getResponseCode: function() { return res.code; },
      getContentText: function() { return res.text; },
      getHeaders: function() { return res.headers || {}; },
      getAllHeaders: function() { return res.headers || {}; }
    };
  }
};

// Reports: Code.gs builds HTML, then asks Drive for a PDF. Here the phone makes the PDF.
var HtmlService = {
  createHtmlOutput: function(html) {
    var out = {
      html: String(html || ''),
      setTitle: function() { return out; }, addMetaTag: function() { return out; },
      getContent: function() { return out.html; },
      getAs: function() {
        var blob = { html: out.html, name: 'report.pdf', setName: function(n) { blob.name = n; return blob; }, getName: function() { return blob.name; } };
        return blob;
      }
    };
    return out;
  }
};
var DriveApp = {
  getFoldersByName: function() { return { hasNext: function() { return false; }, next: function() { return null; } }; },
  createFolder: function(name) {
    return {
      createFile: function(blob) {
        var url = __host.makePdf(blob.html, blob.name);
        return { getUrl: function() { return url; }, getName: function() { return blob.name; }, setSharing: function() { return this; } };
      }
    };
  },
  Access: {}, Permission: {}
};
var ScriptApp = {
  getService: function() { return { getUrl: function() { return ''; } }; },
  getProjectTriggers: function() { return []; },
  deleteTrigger: function() {},
  newTrigger: function() { var b = { timeBased: function() { return b; }, everyDays: function() { return b; }, atHour: function() { return b; }, create: function() { return b; } }; return b; }
};
var ContentService = { MimeType: { JSON: 'json' }, createTextOutput: function(t) { return { setMimeType: function() { return this; }, getContent: function() { return t; } }; } };

// ---------- entry points called by the app ----------

// Creates the sheets a new user needs. profile: { feet, inches, gender, activity, weightLbs, age, goalWeight, deficit }
function __setupNewUser(profileJson) {
  __loadStore();
  var p = JSON.parse(profileJson || '{}');
  var ss = SpreadsheetApp.getActiveSpreadsheet();
  if (!ss.getSheetByName(SHEETS.PROFILE)) {
    ss.insertSheet(SHEETS.PROFILE).appendRow(['Feet', 'Inches', 'Gender', 'Activity', 'Start Weight (lbs)', 'Weight (lbs)',
      'Calorie Target', 'Protein Target', 'Fiber Target', 'Age']);
  }
  if (!ss.getSheetByName(SHEETS.DAILY)) ss.insertSheet(SHEETS.DAILY).appendRow(['Date', 'Time', 'Food', 'Calories', 'Protein', 'Fiber', 'Steps', 'Meal', 'Grams']);
  if (!ss.getSheetByName(SHEETS.WEIGHT)) ss.insertSheet(SHEETS.WEIGHT).appendRow(['Date', 'Weight (lbs)']);
  ensureProfileHeaders_();
  getHealthSheet_();
  getOrCreateMealSheet();
  getOrCreateSheet_(SHEETS.FAVS, FAV_HEADERS);
  getOrCreateSheet_(SHEETS.MEMORY, FOOD_MEMORY_HEADERS);
  __saveProfile(JSON.stringify(p));
  if (p.weightLbs > 0 && readWeightSeries_().length === 0) upsertWeight_(todayIso_(), round1_(p.weightLbs));
  try { calculateTargets(); } catch (e) {}
  __saveStore();
  return true;
}

function __getProfile() {
  __loadStore();
  if (!SpreadsheetApp.getActiveSpreadsheet().getSheetByName(SHEETS.PROFILE)) return 'null';
  return JSON.stringify(readProfile_());
}

function __saveProfile(profileJson) {
  __loadStore();
  var p = JSON.parse(profileJson || '{}');
  var sheet = getSheet_(SHEETS.PROFILE);
  var cur = sheet.getRange('A2:F2').getValues()[0];
  function pick(v, old) { return v === undefined || v === null || v === '' ? old : v; }
  sheet.getRange('A2:F2').setValues([[pick(p.feet, cur[0]), pick(p.inches, cur[1]), pick(p.gender, cur[2]),
    pick(p.activity, cur[3] || 1.2), pick(p.startWeight, cur[4] || p.weightLbs || ''), pick(p.weightLbs, cur[5])]]);
  if (p.age !== undefined) sheet.getRange('J2').setValue(p.age);
  ensureProfileHeaders_();
  if (p.goalWeight !== undefined) sheet.getRange('K2').setValue(p.goalWeight === null ? '' : p.goalWeight);
  if (p.deficit !== undefined) sheet.getRange('L2').setValue(p.deficit);
  if (p.plan !== undefined) savePlan_(p);
  try { calculateTargets(); } catch (e) {}
  __saveStore();
  return true;
}

function __hasUser() {
  __loadStore();
  return !!SpreadsheetApp.getActiveSpreadsheet().getSheetByName(SHEETS.PROFILE);
}

function __call(fn, argsJson) {
  try {
    __loadStore();
    var f = API_FUNCTIONS[fn];
    if (!f) throw new Error('Unknown function: ' + fn);
    var today = todayIso_();
    if (__store.meta.lastRecalc !== today && __hasUser()) {
      try { calculateTargets(); } catch (e) {}
      __store.meta.lastRecalc = today; __dirty = true;
    }
    var result = f.apply(null, JSON.parse(argsJson || '[]'));
    __saveStore();
    return JSON.stringify({ ok: true, result: result === undefined ? null : result });
  } catch (e) {
    try { __saveStore(); } catch (e2) {}
    return JSON.stringify({ ok: false, error: String(e && e.message ? e.message : e) });
  }
}
