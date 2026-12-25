(function () {
  "use strict";

  var COMMAND = "irm https://github.com/nulkode/windevui.conf/raw/main/setup.ps1 | iex";

  /* Copy install command */
  var copyButton = document.getElementById("copy-button");
  var copyStatus = document.getElementById("copy-status");
  var copyTimer = null;

  function announceCopy(success) {
    if (!copyButton || !copyStatus) {
      return;
    }
    copyButton.textContent = success ? "Copied" : "Copy failed";
    copyButton.dataset.copied = success ? "true" : "false";
    copyStatus.textContent = success
      ? "PowerShell install command copied to clipboard."
      : "Could not copy automatically. Select the command text to copy.";

    if (copyTimer) {
      window.clearTimeout(copyTimer);
    }
    copyTimer = window.setTimeout(function () {
      copyButton.textContent = "Copy";
      copyButton.dataset.copied = "false";
    }, 2000);
  }

  function fallbackCopy(text) {
    var area = document.createElement("textarea");
    area.value = text;
    area.setAttribute("readonly", "");
    area.style.position = "fixed";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.select();
    var ok = false;
    try {
      ok = document.execCommand("copy");
    } catch (_err) {
      ok = false;
    }
    document.body.removeChild(area);
    return ok;
  }

  if (copyButton) {
    copyButton.addEventListener("click", function () {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(COMMAND).then(
          function () {
            announceCopy(true);
          },
          function () {
            announceCopy(fallbackCopy(COMMAND));
          }
        );
      } else {
        announceCopy(fallbackCopy(COMMAND));
      }
    });
  }

  /* Accessible screenshot tabs */
  var tabs = Array.prototype.slice.call(document.querySelectorAll('[role="tab"]'));
  var panels = Array.prototype.slice.call(document.querySelectorAll('[role="tabpanel"]'));
  var activeIndex = 0;

  function selectTab(index, shouldFocus) {
    if (index < 0 || index >= tabs.length) {
      return;
    }
    activeIndex = index;

    tabs.forEach(function (tab, i) {
      var selected = i === index;
      tab.setAttribute("aria-selected", selected ? "true" : "false");
      tab.setAttribute("tabindex", selected ? "0" : "-1");
    });

    panels.forEach(function (panel, i) {
      panel.hidden = i !== index;
    });

    if (shouldFocus) {
      tabs[index].focus();
    }
  }

  tabs.forEach(function (tab, index) {
    tab.addEventListener("click", function () {
      selectTab(index, false);
    });

    tab.addEventListener("keydown", function (event) {
      if (event.key === "ArrowRight") {
        event.preventDefault();
        selectTab((index + 1) % tabs.length, true);
      } else if (event.key === "ArrowLeft") {
        event.preventDefault();
        selectTab((index - 1 + tabs.length) % tabs.length, true);
      } else if (event.key === "Home") {
        event.preventDefault();
        selectTab(0, true);
      } else if (event.key === "End") {
        event.preventDefault();
        selectTab(tabs.length - 1, true);
      }
    });
  });

  /* Lightbox dialog for full-size screenshots */
  var lightbox = document.getElementById("lightbox-dialog");
  var lightboxImage = document.getElementById("lightbox-image");
  var lightboxTitle = document.getElementById("lightbox-title");
  var expandButton = document.getElementById("expand-button");
  var lightboxPrev = document.getElementById("lightbox-prev");
  var lightboxNext = document.getElementById("lightbox-next");
  var triggers = Array.prototype.slice.call(document.querySelectorAll(".screenshot-trigger"));

  function syncLightbox() {
    if (!lightboxImage || !lightboxTitle) {
      return;
    }
    var panel = panels[activeIndex];
    var img = panel ? panel.querySelector("img") : null;
    if (!img) {
      return;
    }
    lightboxImage.src = img.getAttribute("src") || "";
    lightboxImage.alt = img.getAttribute("alt") || "";
    lightboxTitle.textContent = tabs[activeIndex] ? tabs[activeIndex].textContent : "Screenshot";
  }

  function openLightbox() {
    if (!lightbox || typeof lightbox.showModal !== "function") {
      return;
    }
    syncLightbox();
    lightbox.showModal();
  }

  if (expandButton) {
    expandButton.addEventListener("click", openLightbox);
  }

  triggers.forEach(function (trigger) {
    trigger.addEventListener("click", openLightbox);
  });

  if (lightboxPrev) {
    lightboxPrev.addEventListener("click", function () {
      selectTab((activeIndex - 1 + tabs.length) % tabs.length, false);
      syncLightbox();
    });
  }

  if (lightboxNext) {
    lightboxNext.addEventListener("click", function () {
      selectTab((activeIndex + 1) % tabs.length, false);
      syncLightbox();
    });
  }

  if (lightbox) {
    lightbox.addEventListener("keydown", function (event) {
      if (event.key === "ArrowLeft") {
        event.preventDefault();
        selectTab((activeIndex - 1 + tabs.length) % tabs.length, false);
        syncLightbox();
      } else if (event.key === "ArrowRight") {
        event.preventDefault();
        selectTab((activeIndex + 1) % tabs.length, false);
        syncLightbox();
      }
    });
  }

  /* Privacy and legal dialog */
  var legalDialog = document.getElementById("legal-dialog");
  var openLegalButton = document.getElementById("open-legal");

  if (openLegalButton && legalDialog && typeof legalDialog.showModal === "function") {
    openLegalButton.addEventListener("click", function () {
      legalDialog.showModal();
    });
  }

  /* Close buttons and backdrop click for all dialogs */
  var dialogs = [legalDialog, lightbox];
  dialogs.forEach(function (dialog) {
    if (!dialog) {
      return;
    }
    var closeButtons = dialog.querySelectorAll("[data-close-dialog]");
    closeButtons.forEach(function (btn) {
      btn.addEventListener("click", function () {
        dialog.close();
      });
    });

    dialog.addEventListener("click", function (event) {
      if (event.target === dialog) {
        dialog.close();
      }
    });
  });
})();
