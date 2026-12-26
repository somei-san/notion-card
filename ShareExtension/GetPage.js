// Safariのページから、題名とURL、選んでいる文章を読む（docs/editing.md 2.11）
var ExtensionPreprocessingJS = {
  run: function (args) {
    args.completionFunction({
      title: document.title,
      url: document.URL,
      selection: String(window.getSelection() || ""),
    });
  },
};
