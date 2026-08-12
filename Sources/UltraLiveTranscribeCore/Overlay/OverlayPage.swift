import Foundation

enum OverlayPage {
    static let html = #"""
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <meta name="color-scheme" content="dark">
      <title>Ultra Live Transcribe Overlay</title>
      <style>
        :root {
          color-scheme: dark;
          --caption-lines: 2;
          --caption-font-size: 60px;
          --caption-alignment: center;
          --caption-background-opacity: 0;
          --pos-x: 0.5;
          --pos-y: 0.94;
          --caption-width: 0.70;
          --cohost-x: 0.02;
          --cohost-y: 0.72;
          --cohost-visible: 1;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", system-ui, sans-serif;
        }

        html,
        body {
          width: 100%;
          height: 100%;
          margin: 0;
          overflow: hidden;
          background: transparent !important;
        }

        body {
          position: relative;
          box-sizing: border-box;
        }

        #caption-viewport {
          position: absolute;
          display: flex;
          width: calc(var(--caption-width) * 100vw);
          height: min(
            calc(var(--caption-lines) * 1.16em),
            100vh
          );
          left: calc(var(--pos-x) * 100vw - var(--caption-width) * 50vw);
          bottom: calc((1 - var(--pos-y)) * 100vh);
          min-width: 0;
          align-items: flex-end;
          overflow: hidden;
          color: #fff;
          font-size: var(--caption-font-size);
          font-weight: 650;
          line-height: 1.16;
          letter-spacing: -0.015em;
          text-align: var(--caption-alignment);
          overflow-wrap: normal;
          word-break: normal;
          text-shadow:
            0 2px 3px rgba(0, 0, 0, 1),
            0 0 7px rgba(0, 0, 0, 0.98),
            0 0 16px rgba(0, 0, 0, 0.92);
        }

        #transcript {
          box-sizing: border-box;
          width: 100%;
          padding: 0.10em 0.28em 0.12em;
          border-radius: 0.14em;
          background: rgba(0, 0, 0, var(--caption-background-opacity));
        }

        #transcript[data-empty="true"] {
          padding: 0;
        }

        #partial {
          color: rgba(255, 255, 255, 0.72);
        }

        /* ── Co-host panel ─────────────────────────────────────────── */

        #cohost-panel {
          position: absolute;
          left: calc(var(--cohost-x) * 100vw);
          top: calc(var(--cohost-y) * 100vh);
          width: 300px;
          max-width: min(300px, 36vw);
          background: rgba(0, 0, 0, 0.72);
          border-radius: 10px;
          padding: 11px 14px 13px;
          box-shadow: 0 4px 20px rgba(0,0,0,0.55);
          border: 1px solid rgba(255,255,255,0.08);
          opacity: var(--cohost-visible);
          display: none;
          pointer-events: none;
        }

        #cohost-panel.has-content {
          display: block;
        }

        .cohost-header {
          display: flex;
          align-items: center;
          gap: 6px;
          margin-bottom: 7px;
        }

        .cohost-badge {
          font-size: 9px;
          font-weight: 700;
          letter-spacing: 0.10em;
          color: rgba(255,255,255,0.45);
          text-transform: uppercase;
        }

        .cohost-topic {
          font-size: 12.5px;
          font-weight: 650;
          color: rgba(255,255,255,0.88);
          line-height: 1.3;
          margin-bottom: 8px;
          overflow: hidden;
          display: -webkit-box;
          -webkit-line-clamp: 2;
          -webkit-box-orient: vertical;
        }

        .cohost-divider {
          height: 1px;
          background: rgba(255,255,255,0.10);
          margin-bottom: 8px;
        }

        .cohost-question {
          font-size: 13.5px;
          font-weight: 500;
          color: #56d9a0;
          line-height: 1.42;
          overflow: hidden;
          display: -webkit-box;
          -webkit-line-clamp: 4;
          -webkit-box-orient: vertical;
        }

      </style>
    </head>
    <body data-state="idle">
      <div id="caption-viewport">
        <div id="transcript" role="status" aria-live="polite" aria-atomic="true" data-empty="true">
          <span id="committed"></span><span id="partial"></span>
        </div>
      </div>
      <div id="cohost-panel" role="complementary" aria-label="Co-host">
        <div class="cohost-header">
          <span class="cohost-badge">Co-host</span>
        </div>
        <div class="cohost-topic" id="cohost-topic"></div>
        <div class="cohost-divider"></div>
        <div class="cohost-question" id="cohost-question"></div>
      </div>
      <script>
        (() => {
          "use strict";

          const viewport = document.getElementById("caption-viewport");
          const transcript = document.getElementById("transcript");
          const committed = document.getElementById("committed");
          const partial = document.getElementById("partial");
          const cohostPanel = document.getElementById("cohost-panel");
          const cohostTopic = document.getElementById("cohost-topic");
          const cohostQuestion = document.getElementById("cohost-question");
          let revision = -1;
          let committedWords = [];
          let partialWords = [];

          const clampNumber = (value, minimum, maximum, fallback) => {
            const number = Number(value);
            return Number.isFinite(number)
              ? Math.min(maximum, Math.max(minimum, number))
              : fallback;
          };

          const applyStyle = (style) => {
            if (!style || typeof style !== "object") return;
            const lines = Math.round(clampNumber(style.lineCount, 1, 4, 2));
            const fontSize = Math.round(clampNumber(style.fontSize, 28, 96, 60));
            const opacity = clampNumber(style.backgroundOpacity, 0, 0.8, 0);
            const alignments = { leading: "left", center: "center", trailing: "right" };
            const alignment = alignments[style.alignment] || "center";
            const posX = clampNumber(style.positionX, 0, 1, 0.5);
            const posY = clampNumber(style.positionY, 0, 1, 0.94);
            const captionWidth = clampNumber(style.captionWidth, 0.2, 1, 0.70);
            document.documentElement.style.setProperty("--caption-lines", String(lines));
            document.documentElement.style.setProperty("--caption-font-size", `${fontSize}px`);
            document.documentElement.style.setProperty("--caption-alignment", alignment);
            document.documentElement.style.setProperty("--caption-background-opacity", String(opacity));
            document.documentElement.style.setProperty("--pos-x", String(posX));
            document.documentElement.style.setProperty("--pos-y", String(posY));
            document.documentElement.style.setProperty("--caption-width", String(captionWidth));
          };

          const applyCohostStyle = (style) => {
            if (!style || typeof style !== "object") return;
            const x = clampNumber(style.positionX, 0, 1, 0.02);
            const y = clampNumber(style.positionY, 0, 1, 0.72);
            document.documentElement.style.setProperty("--cohost-x", String(x));
            document.documentElement.style.setProperty("--cohost-y", String(y));
            document.documentElement.style.setProperty("--cohost-visible", style.visible === false ? "0" : "1");
          };

          const wordsFrom = (value) => (
            typeof value === "string"
              ? value.trim().split(/\s+/).filter(Boolean)
              : []
          );

          const writeTranscript = () => {
            const committedText = committedWords.join(" ");
            const partialText = partialWords.join(" ");
            committed.textContent = committedText + (committedText && partialText ? " " : "");
            partial.textContent = partialText;
            transcript.dataset.empty = String(!committedText && !partialText);
          };

          const fitLatestWords = () => {
            writeTranscript();
            while (
              committedWords.length + partialWords.length > 1 &&
              transcript.scrollHeight > viewport.clientHeight + 1
            ) {
              if (committedWords.length > 0) {
                committedWords.shift();
              } else {
                partialWords.shift();
              }
              writeTranscript();
            }
          };

          const applySnapshot = (snapshot) => {
            if (!snapshot || typeof snapshot !== "object") return;
            if (typeof snapshot.revision === "number" && snapshot.revision < revision) return;
            if (typeof snapshot.revision === "number") revision = snapshot.revision;

            committedWords = wordsFrom(snapshot.committed);
            partialWords = wordsFrom(snapshot.partial);
            applyStyle(snapshot.style);
            document.body.dataset.state = typeof snapshot.state === "string" ? snapshot.state : "idle";
            fitLatestWords();
          };

          const applyCohost = (data) => {
            if (!data || typeof data !== "object") return;
            const snap = data.snapshot;
            if (!snap) return;
            applyCohostStyle(data.style);
            cohostTopic.textContent = typeof snap.topic === "string" ? snap.topic : "";
            cohostQuestion.textContent = typeof snap.question === "string" ? snap.question : "";
            cohostPanel.classList.add("has-content");
          };

          const source = new EventSource("/events");
          source.addEventListener("open", () => { revision = -1; });
          source.addEventListener("transcript", (event) => {
            try { applySnapshot(JSON.parse(event.data)); } catch (_) {}
          });
          source.addEventListener("cohost", (event) => {
            try { applyCohost(JSON.parse(event.data)); } catch (_) {}
          });
        })();
      </script>
    </body>
    </html>
    """#
}
