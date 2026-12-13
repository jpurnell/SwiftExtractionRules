import Foundation

/// The fixed collector: the one script a WebKit consumer runs in a loaded page to read what a ``PageRecipe`` asks for.
///
/// Reading a loaded page is one of the two actions in a scraper with side effects, so it is fixed code. The consumer
/// ships ``script``, and a rule set may only supply a ``PageRecipe``, whose text reaches the script as **one string
/// argument** that the script `JSON.parse`s: the recipe is never concatenated into code, so no selector, name or read
/// can end a string, open a statement or become anything but data.
///
/// ```text
/// try RecipeValidator.validate(recipe)
/// let arguments = try PageCollector.arguments(for: recipe)
/// let result = try await webView.callAsyncJavaScript(
///     PageCollector.script, arguments: arguments, in: nil, contentWorld: .page)
/// // result is a String: the snapshot, as JSON text.
/// ```
///
/// This package imports no WebKit; the consumer calls `callAsyncJavaScript` (or any equivalent that runs a function
/// body with named arguments). Run it in the **page's own world** (`.page`) if the recipe's selectors may need to see
/// the page's DOM only: the script uses nothing but the DOM and the page's `location`, so a separate content world
/// works too, and is the safer choice when the page is hostile.
///
/// ## What the script does
///
/// - Reads only: it uses `querySelectorAll`, `textContent`, `getAttribute` and `cloneNode`. It never writes to the page,
///   navigates, fetches, stores, listens for events or runs any text as code (no `eval`, no `Function`, no markup
///   assignment), and **it never executes the page's own script text**: a `<script>` is read with `textContent`, which
///   does not run it.
/// - Treats every selector as hostile even though the validator has checked it: a selector over 128 characters is not
///   handed to the selector engine, and every call to the engine is inside `try`/`catch`, so a selector that is
///   invalid is an empty result and never an exception that escapes.
/// - Removes a read's exclusions from a **clone** of the element, never from the live page, and turns each `<br>` in
///   the clone into a line feed for `textWithLineBreaks`.
/// - Reads only the allow-listed attributes (`src`, `href`, `content`, `value`) and only the two text reads.
/// - Caps what it returns (see below) and says so.
///
/// ## The snapshot
///
/// The script returns the snapshot as a JSON **string**:
///
/// ```json
/// { "path": "/p/abc/", "blocks": ["{...}", "{...}"], "scripts": ["..."], "dom": {"caption": "text", "video": null} }
/// ```
///
/// - `path` is the page's `location.pathname`.
/// - `blocks` holds one string per element matched by the recipe's `jsonBlocks` selectors (the element's text
///   content), grouped by selector in the order the recipe lists them, in document order within a selector.
/// - `scripts` holds one string per element matched by the `scriptTexts` selectors, the raw text, in the same order.
/// - `dom` has one member per read, named as the read is, whose value is a string or `null` (no element, no such
///   attribute, or the value was dropped by a cap). The first match of the selector is the one read.
/// - `truncated` is the boolean `true`, **present only when a cap was hit**; it is otherwise absent.
///
/// A program reads these members with the ordinary operators (`member`, `elements`, `parseJSON`,
/// `stringAfterKey`): see <doc:WritingExtractionRules>, "Reading a page and calling an endpoint".
///
/// ## The caps
///
/// | Cap | Value | What happens |
/// |---|---|---|
/// | Matches per selector | 256 | the first 256 are returned and `truncated` is set |
/// | One string, as it is written in the snapshot (JSON-escaped, with its quotes) | 4 MiB (4,194,304 bytes) | the item is dropped whole and `truncated` is set; later items are still read |
/// | The whole snapshot | 8 MiB (8,388,608 bytes) | the item that would pass it is dropped whole, `truncated` is set, and nothing after it is read |
///
/// Sizes are counted in UTF-8 bytes of the JSON text the snapshot will contain, with a fixed 1 KiB reserve for the
/// structure, so the snapshot string is never larger than 8 MiB and **no string is ever cut**: an item is whole or it is
/// absent. Text that is not well formed (a lone UTF-16 surrogate) has the offending unit replaced by U+FFFD, so the
/// snapshot is always strict RFC 8259 JSON that ``BoundedJSON`` accepts.
///
/// **The default limits read any snapshot, with no tuning.** The default ``ExtractionLimits/inputStringBytes`` is 4 MiB,
/// the cap for one item, and the default ``ExtractionLimits/inputBytes`` is 8 MiB, the snapshot's own ceiling. A rule
/// still cannot emit such a string: output strings are bounded by ``ExtractionLimits/stringBytes`` (64 KiB), so a rule
/// searches a large item and emits a part of it.
public enum PageCollector {
    /// The name of the one argument the script reads: its value is the recipe's JSON text.
    public static let argumentName = "recipe"

    /// The arguments to pass with ``script``: the recipe, validated and written as one JSON string.
    ///
    /// - Parameter recipe: The recipe. It is checked with ``RecipeValidator/validate(_:)`` first, so a recipe the
    ///   validator would refuse is never given to a page.
    /// - Returns: A dictionary with the single key ``argumentName``.
    /// - Throws: The rejection from ``RecipeValidator/validate(_:)``.
    public static func arguments(for recipe: PageRecipe) throws(ExtractionRejection) -> [String: String] {
        try RecipeValidator.validate(recipe)
        return [argumentName: String(decoding: recipe.encoded(), as: UTF8.self)]
    }

    /// The collector, as the body of an asynchronous function that takes one argument, `recipe`, and returns the snapshot
    /// as a JSON string. See the type's documentation for what it does and does not do.
    public static let script = #"""
    "use strict";
    const MAX_LIST = 16;
    const MAX_EXCLUDING = 4;
    const MAX_SELECTOR = 128;
    const MAX_MATCHES = 256;
    const MAX_STRING = 4194304;
    const MAX_TOTAL = 8388608;
    const RESERVE = 1024;
    const ATTRIBUTES = ["src", "href", "content", "value"];
    const NAME = /^[A-Za-z][A-Za-z0-9_]{0,31}$/;

    let truncated = false;
    let stopped = false;
    let total = RESERVE;

    function utf8Length(text) {
      let bytes = 0;
      for (let i = 0; i < text.length; i++) {
        const unit = text.charCodeAt(i);
        if (unit < 0x80) {
          bytes += 1;
        } else if (unit < 0x800) {
          bytes += 2;
        } else if (unit >= 0xD800 && unit <= 0xDBFF && i + 1 < text.length && (text.charCodeAt(i + 1) & 0xFC00) === 0xDC00) {
          bytes += 4;
          i++;
        } else {
          bytes += 3;
        }
      }
      return bytes;
    }

    function wellFormed(text) {
      let result = "";
      let start = 0;
      for (let i = 0; i < text.length; i++) {
        const unit = text.charCodeAt(i);
        if (unit >= 0xD800 && unit <= 0xDBFF && i + 1 < text.length && (text.charCodeAt(i + 1) & 0xFC00) === 0xDC00) {
          i++;
        } else if (unit >= 0xD800 && unit <= 0xDFFF) {
          result += text.slice(start, i) + "�";
          start = i + 1;
        }
      }
      return start === 0 ? text : result + text.slice(start);
    }

    function admit(text) {
      if (stopped || typeof text !== "string") {
        return null;
      }
      if (text.length > MAX_STRING) {
        truncated = true;
        return null;
      }
      const clean = wellFormed(text);
      const cost = utf8Length(JSON.stringify(clean));
      if (cost > MAX_STRING) {
        truncated = true;
        return null;
      }
      if (total + cost + 1 > MAX_TOTAL) {
        truncated = true;
        stopped = true;
        return null;
      }
      total += cost + 1;
      return clean;
    }

    function query(root, selector) {
      if (typeof selector !== "string" || selector.length === 0 || selector.length > MAX_SELECTOR) {
        return [];
      }
      try {
        return root.querySelectorAll(selector);
      } catch (error) {
        return [];
      }
    }

    function stringList(value, limit) {
      if (!Array.isArray(value)) {
        return [];
      }
      return value.slice(0, limit).filter(function (item) { return typeof item === "string"; });
    }

    function collect(selectors) {
      const out = [];
      for (const selector of selectors) {
        if (stopped) {
          break;
        }
        const found = query(document, selector);
        if (found.length > MAX_MATCHES) {
          truncated = true;
        }
        const count = Math.min(found.length, MAX_MATCHES);
        for (let i = 0; i < count && !stopped; i++) {
          const text = admit(found[i].textContent);
          if (text !== null) {
            out.push(text);
          }
        }
      }
      return out;
    }

    function clonedText(element, spec) {
      const clone = element.cloneNode(true);
      for (const selector of spec.excluding) {
        const found = query(clone, selector);
        for (let i = 0; i < found.length; i++) {
          const node = found[i];
          if (node.parentNode !== null) {
            node.parentNode.removeChild(node);
          }
        }
      }
      if (spec.read === "textWithLineBreaks") {
        const breaks = clone.querySelectorAll("br");
        for (let i = 0; i < breaks.length; i++) {
          const node = breaks[i];
          if (node.parentNode !== null) {
            node.parentNode.replaceChild(document.createTextNode("\n"), node);
          }
        }
      }
      return clone.textContent;
    }

    function readOne(spec) {
      if (stopped || spec.selector === null || spec.read === null) {
        return null;
      }
      const found = query(document, spec.selector);
      if (found.length === 0) {
        return null;
      }
      const element = found[0];
      let text = null;
      if (ATTRIBUTES.indexOf(spec.read) >= 0) {
        text = element.getAttribute(spec.read);
      } else if (spec.read === "text" && spec.excluding.length === 0) {
        text = element.textContent;
      } else {
        text = clonedText(element, spec);
      }
      return admit(text);
    }

    function readSpecs(value) {
      const specs = [];
      if (!Array.isArray(value)) {
        return specs;
      }
      for (const item of value.slice(0, MAX_LIST)) {
        if (typeof item !== "object" || item === null || typeof item.name !== "string" || !NAME.test(item.name)) {
          continue;
        }
        const kind = item.read;
        const known = kind === "text" || kind === "textWithLineBreaks" || ATTRIBUTES.indexOf(kind) >= 0;
        specs.push({
          name: item.name,
          selector: typeof item.selector === "string" ? item.selector : null,
          read: known ? kind : null,
          excluding: stringList(item.excluding, MAX_EXCLUDING)
        });
      }
      return specs;
    }

    let parsed = null;
    try {
      parsed = JSON.parse(recipe);
    } catch (error) {
      parsed = null;
    }
    const wanted = (typeof parsed === "object" && parsed !== null && !Array.isArray(parsed)) ? parsed : {};

    const path = admit(String(location.pathname));
    const blocks = collect(stringList(wanted.jsonBlocks, MAX_LIST));
    const scripts = collect(stringList(wanted.scriptTexts, MAX_LIST));
    const dom = Object.create(null);
    for (const spec of readSpecs(wanted.reads)) {
      dom[spec.name] = readOne(spec);
    }

    const snapshot = { path: path === null ? "" : path, blocks: blocks, scripts: scripts, dom: dom };
    if (truncated) {
      snapshot.truncated = true;
    }
    return JSON.stringify(snapshot);
    """#
}
