// Safari runs this in the page being shared, so the recipe is read as the person sees it.
var ExtensionPreprocessingJS = {
  run: function (parameters) {
    var structured = Array.prototype.map.call(
      document.querySelectorAll('script[type="application/ld+json"]'),
      function (script) { return script.textContent; }
    ).filter(function (text) { return /recipe/i.test(text) && text.length < 500000; });
    parameters.completionFunction({
      title: document.title,
      url: location.href,
      selection: String(window.getSelection() || ""),
      structured: structured,
      text: document.body ? document.body.innerText.slice(0, 400000) : ""
    });
  }
};
