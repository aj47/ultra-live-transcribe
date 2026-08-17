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
          --cohost-width: 300px;
          --cohost-height: 96px;
          --cohost-font-size: 12.5px;
          --cohost-copy-scale: 1;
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

        body.editor-mode {
          background:
            linear-gradient(rgba(255,255,255,0.035) 1px, transparent 1px),
            linear-gradient(90deg, rgba(255,255,255,0.035) 1px, transparent 1px),
            #171a1f;
          background-size: 32px 32px;
        }

        #editor-chrome {
          position: fixed;
          z-index: 20;
          top: 12px;
          left: 12px;
          right: 12px;
          display: none;
          align-items: center;
          gap: 10px;
          flex-wrap: wrap;
          box-sizing: border-box;
          padding: 9px 11px;
          border: 1px solid rgba(255,255,255,0.14);
          border-radius: 9px;
          background: rgba(12,14,17,0.92);
          color: rgba(255,255,255,0.86);
          font: 11px/1.2 -apple-system, BlinkMacSystemFont, system-ui, sans-serif;
          box-shadow: 0 8px 28px rgba(0,0,0,0.28);
          user-select: none;
        }

        body.editor-mode #editor-chrome {
          display: flex;
        }

        .editor-title {
          color: #56d9a0;
          font: 700 10px/1 -apple-system, BlinkMacSystemFont, system-ui, sans-serif;
          letter-spacing: 0.10em;
          white-space: nowrap;
        }

        .editor-help {
          color: rgba(255,255,255,0.48);
          white-space: nowrap;
        }

        .editor-control {
          display: inline-flex;
          align-items: center;
          gap: 5px;
          white-space: nowrap;
        }

        .editor-control input[type="range"] {
          width: 78px;
          accent-color: #56d9a0;
        }

        .editor-control select {
          min-width: 58px;
          padding: 2px 4px;
          border: 1px solid rgba(255,255,255,0.16);
          border-radius: 4px;
          background: #242830;
          color: rgba(255,255,255,0.86);
          font: inherit;
        }

        .editor-value {
          min-width: 25px;
          color: rgba(255,255,255,0.58);
          font-variant-numeric: tabular-nums;
          text-align: right;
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
          z-index: 2;
        }

        body.editor-mode #caption-viewport {
          cursor: grab;
          outline: 1px dashed rgba(107,173,255,0.82);
          outline-offset: 7px;
          pointer-events: auto;
        }

        body.editor-mode #caption-viewport:active,
        body.editor-mode #cohost-panel:active {
          cursor: grabbing;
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
          left: max(0px, min(calc(var(--cohost-x) * 100vw), calc(100vw - 180px)));
          top: max(0px, min(calc(var(--cohost-y) * 100vh), calc(100vh - 60px)));
          width: min(var(--cohost-width), max(180px, calc((1 - var(--cohost-x)) * 100vw - 16px)));
          height: min(var(--cohost-height), max(60px, calc((1 - var(--cohost-y)) * 100vh - 16px)));
          box-sizing: border-box;
          overflow: hidden;
          background: rgba(0, 0, 0, 0.72);
          border-radius: 10px;
          padding: 11px 14px 13px;
          box-shadow: 0 4px 20px rgba(0,0,0,0.55);
          border: 1px solid rgba(255,255,255,0.08);
          opacity: var(--cohost-visible);
          display: none;
          flex-direction: column;
          pointer-events: none;
          z-index: 3;
        }

        body.editor-mode #cohost-panel {
          display: flex;
          pointer-events: auto;
          cursor: grab;
          outline: 1px dashed rgba(86,217,160,0.82);
          outline-offset: 5px;
        }

        #cohost-panel.has-content {
          display: flex;
        }

        .cohost-header {
          flex: 0 0 auto;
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

        .cohost-copy {
          flex: 1 1 auto;
          min-height: 0;
          overflow: hidden;
          display: flex;
          flex-direction: column;
          gap: 5px;
        }

        .cohost-history {
          flex: 0 0 auto;
          min-height: 0;
          overflow: hidden;
          display: flex;
          flex-direction: column;
          gap: 2px;
        }

        .cohost-history-title {
          overflow: hidden;
          color: rgba(255,255,255,0.30);
          font-size: calc(var(--cohost-font-size) * 0.72 * var(--cohost-copy-scale));
          font-weight: 500;
          line-height: 1.12;
          white-space: nowrap;
          text-overflow: ellipsis;
        }

        .cohost-history-title::before {
          content: "";
          display: inline-block;
          width: 0.32em;
          height: 0.32em;
          margin: 0 0.45em 0.08em 0.05em;
          border-radius: 50%;
          background: currentColor;
          vertical-align: middle;
        }

        .cohost-topic {
          flex: 0 0 auto;
          font-size: calc(var(--cohost-font-size) * var(--cohost-copy-scale));
          font-weight: 650;
          color: rgba(255,255,255,0.88);
          line-height: 1.18;
          overflow: hidden;
          display: -webkit-box;
          -webkit-line-clamp: 4;
          -webkit-box-orient: vertical;
          overflow-wrap: anywhere;
        }

        /* The title should be able to use the full panel instead of being
           cut off by the compact headline clamp. */
        .cohost-copy[data-content-count="1"] > :not([hidden]) {
          flex: 1 1 auto;
          -webkit-line-clamp: 8;
        }

      </style>
    </head>
    <body data-state="idle">
      <div id="editor-chrome" aria-label="OBS overlay editor">
        <span class="editor-title">OBS OVERLAY EDITOR</span>
        <span class="editor-help">Drag the blue caption or green co-host panel.</span>
        <label class="editor-control">Font
          <input id="editor-font" type="range" min="28" max="96" step="1">
          <span class="editor-value" id="editor-font-value"></span>
        </label>
        <label class="editor-control">Width
          <input id="editor-width" type="range" min="20" max="100" step="1">
          <span class="editor-value" id="editor-width-value"></span>
        </label>
        <label class="editor-control">Lines
          <select id="editor-lines">
            <option value="1">1</option>
            <option value="2">2</option>
            <option value="3">3</option>
            <option value="4">4</option>
          </select>
        </label>
        <label class="editor-control">Align
          <select id="editor-alignment">
            <option value="leading">Left</option>
            <option value="center">Center</option>
            <option value="trailing">Right</option>
          </select>
        </label>
        <label class="editor-control">BG
          <input id="editor-background" type="range" min="0" max="80" step="5">
          <span class="editor-value" id="editor-background-value"></span>
        </label>
        <label class="editor-control">Panel W
          <input id="editor-cohost-width" type="range" min="180" max="1280" step="10">
          <span class="editor-value" id="editor-cohost-width-value"></span>
        </label>
        <label class="editor-control">Panel H
          <input id="editor-cohost-height" type="range" min="60" max="720" step="5">
          <span class="editor-value" id="editor-cohost-height-value"></span>
        </label>
        <label class="editor-control">Panel Font
          <input id="editor-cohost-font" type="range" min="10" max="120" step="0.5">
          <span class="editor-value" id="editor-cohost-font-value"></span>
        </label>
        <label class="editor-control">
          <input id="editor-cohost-visible" type="checkbox" checked>
          Co-host
        </label>
      </div>
      <div id="caption-viewport">
        <div id="transcript" role="status" aria-live="polite" aria-atomic="true" data-empty="true">
          <span id="committed"></span><span id="partial"></span>
        </div>
      </div>
      <div id="cohost-panel" role="complementary" aria-label="Co-host topic">
        <div class="cohost-header">
          <span class="cohost-badge">Co-host</span>
        </div>
        <div class="cohost-copy">
          <div class="cohost-history" id="cohost-history" aria-label="Previous co-host topics"></div>
          <div class="cohost-topic" id="cohost-topic"></div>
        </div>
      </div>
      <script>
        (() => {
          "use strict";

          const viewport = document.getElementById("caption-viewport");
          const transcript = document.getElementById("transcript");
          const committed = document.getElementById("committed");
          const partial = document.getElementById("partial");
          const cohostPanel = document.getElementById("cohost-panel");
          const cohostCopy = document.querySelector(".cohost-copy");
          const cohostHistory = document.getElementById("cohost-history");
          const cohostTopic = document.getElementById("cohost-topic");
          const cohostFields = [cohostHistory, cohostTopic];
          const editorMode = new URLSearchParams(window.location.search).get("edit") === "1";
          const editorFont = document.getElementById("editor-font");
          const editorFontValue = document.getElementById("editor-font-value");
          const editorWidth = document.getElementById("editor-width");
          const editorWidthValue = document.getElementById("editor-width-value");
          const editorLines = document.getElementById("editor-lines");
          const editorAlignment = document.getElementById("editor-alignment");
          const editorBackground = document.getElementById("editor-background");
          const editorBackgroundValue = document.getElementById("editor-background-value");
          const editorCohostWidth = document.getElementById("editor-cohost-width");
          const editorCohostWidthValue = document.getElementById("editor-cohost-width-value");
          const editorCohostHeight = document.getElementById("editor-cohost-height");
          const editorCohostHeightValue = document.getElementById("editor-cohost-height-value");
          const editorCohostFont = document.getElementById("editor-cohost-font");
          const editorCohostFontValue = document.getElementById("editor-cohost-font-value");
          const editorCohostVisible = document.getElementById("editor-cohost-visible");
          let revision = -1;
          let committedWords = [];
          let partialWords = [];
          let editorPlaceholder = false;
          let previousTopics = [];
          let currentTopic = "";
          let overlayStyle = {
            lineCount: 2,
            fontSize: 60,
            alignment: "center",
            backgroundOpacity: 0,
            positionX: 0.5,
            positionY: 0.94,
            captionWidth: 0.70,
          };
          let cohostStyle = {
            positionX: 0.02,
            positionY: 0.72,
            width: 300,
            height: 96,
            fontSize: 12.5,
            visible: true,
          };
          let dragState = null;
          let editorFrame = 0;
          let cohostFitFrame = 0;

          const clampNumber = (value, minimum, maximum, fallback) => {
            const number = Number(value);
            return Number.isFinite(number)
              ? Math.min(maximum, Math.max(minimum, number))
              : fallback;
          };

          const syncEditorControls = () => {
            if (!editorMode) return;
            editorFont.value = String(overlayStyle.fontSize);
            editorFontValue.textContent = `${overlayStyle.fontSize}px`;
            editorWidth.value = String(Math.round(overlayStyle.captionWidth * 100));
            editorWidthValue.textContent = `${Math.round(overlayStyle.captionWidth * 100)}%`;
            editorLines.value = String(overlayStyle.lineCount);
            editorAlignment.value = overlayStyle.alignment;
            editorBackground.value = String(Math.round(overlayStyle.backgroundOpacity * 100));
            editorBackgroundValue.textContent = `${Math.round(overlayStyle.backgroundOpacity * 100)}%`;
            editorCohostWidth.value = String(Math.round(cohostStyle.width));
            editorCohostWidthValue.textContent = `${Math.round(cohostStyle.width)}px`;
            editorCohostHeight.value = String(Math.round(cohostStyle.height));
            editorCohostHeightValue.textContent = `${Math.round(cohostStyle.height)}px`;
            editorCohostFont.value = String(cohostStyle.fontSize);
            editorCohostFontValue.textContent = `${cohostStyle.fontSize}px`;
            editorCohostVisible.checked = cohostStyle.visible !== false;
          };

          const applyStyle = (style) => {
            if (!style || typeof style !== "object") return;
            overlayStyle = { ...overlayStyle, ...style };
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
            syncEditorControls();
          };

          const applyCohostStyle = (style) => {
            if (!style || typeof style !== "object") return;
            cohostStyle = { ...cohostStyle, ...style };
            const x = clampNumber(style.positionX, 0, 1, 0.02);
            const y = clampNumber(style.positionY, 0, 1, 0.72);
            const width = clampNumber(style.width, 180, 1280, 300);
            const height = clampNumber(style.height, 60, 720, 96);
            const fontSize = clampNumber(style.fontSize, 10, 120, 12.5);
            cohostStyle = {
              ...cohostStyle,
              ...style,
              positionX: x,
              positionY: y,
              width,
              height,
              fontSize,
              visible: style.visible !== false,
            };
            document.documentElement.style.setProperty("--cohost-x", String(x));
            document.documentElement.style.setProperty("--cohost-y", String(y));
            document.documentElement.style.setProperty("--cohost-width", `${width}px`);
            document.documentElement.style.setProperty("--cohost-height", `${height}px`);
            document.documentElement.style.setProperty("--cohost-font-size", `${fontSize}px`);
            document.documentElement.style.setProperty("--cohost-visible", cohostStyle.visible ? "1" : "0");
            syncEditorControls();
            scheduleCohostFit();
          };

          const fitCohostCopy = () => {
            const visibleFields = cohostFields.filter((field) => !field.hidden && field.textContent);
            document.documentElement.style.setProperty("--cohost-copy-scale", "1");
            if (!visibleFields.length) return;

            const fits = () => visibleFields.every((field) => (
              field.scrollHeight <= field.clientHeight + 1
            ));
            if (fits()) return;

            let lower = 0.25;
            let upper = 1;
            for (let index = 0; index < 10; index += 1) {
              const candidate = (lower + upper) / 2;
              document.documentElement.style.setProperty("--cohost-copy-scale", String(candidate));
              if (fits()) {
                lower = candidate;
              } else {
                upper = candidate;
              }
            }
            document.documentElement.style.setProperty("--cohost-copy-scale", String(lower));
          };

          const scheduleCohostFit = () => {
            if (cohostFitFrame) window.cancelAnimationFrame(cohostFitFrame);
            cohostFitFrame = window.requestAnimationFrame(() => {
              cohostFitFrame = 0;
              fitCohostCopy();
            });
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

          const publishEditorStyle = (target, style) => {
            if (!editorMode) return;
            const params = new URLSearchParams({
              target,
              x: String(style.positionX),
              y: String(style.positionY),
            });
            if (target === "caption") {
              params.set("width", String(style.captionWidth));
              params.set("lines", String(style.lineCount));
              params.set("font", String(style.fontSize));
              params.set("alignment", String(style.alignment));
              params.set("background", String(style.backgroundOpacity));
            } else {
              params.set("visible", style.visible === false ? "false" : "true");
              params.set("width", String(style.width));
              params.set("height", String(style.height));
              params.set("font", String(style.fontSize));
            }
            fetch(`/editor/update?${params.toString()}`, {
              method: "GET",
              cache: "no-store",
            }).catch(() => {});
          };

          const scheduleEditorUpdate = (target) => {
            if (!editorMode || editorFrame) return;
            editorFrame = window.requestAnimationFrame(() => {
              editorFrame = 0;
              publishEditorStyle(target, target === "caption" ? overlayStyle : cohostStyle);
            });
          };

          const updateCaptionStyle = (changes) => {
            overlayStyle = { ...overlayStyle, ...changes };
            applyStyle(overlayStyle);
            scheduleEditorUpdate("caption");
          };

          const updateCohostStyle = (changes) => {
            cohostStyle = { ...cohostStyle, ...changes };
            applyCohostStyle(cohostStyle);
            scheduleEditorUpdate("cohost");
          };

          const fractionFromPointer = (event) => ({
            x: clampNumber(event.clientX / window.innerWidth, 0, 1, 0.5),
            y: clampNumber(event.clientY / window.innerHeight, 0, 1, 0.5),
          });

          const beginDrag = (target, event) => {
            if (!editorMode) return;
            event.preventDefault();
            const point = fractionFromPointer(event);
            const style = target === "caption" ? overlayStyle : cohostStyle;
            dragState = {
              target,
              pointerId: event.pointerId,
              offsetX: point.x - style.positionX,
              offsetY: point.y - style.positionY,
            };
            event.currentTarget.setPointerCapture?.(event.pointerId);
          };

          const moveDrag = (event) => {
            if (!dragState || dragState.pointerId !== event.pointerId) return;
            const point = fractionFromPointer(event);
            const x = clampNumber(point.x - dragState.offsetX, 0, 1, 0.5);
            const y = clampNumber(point.y - dragState.offsetY, 0, 1, 0.72);
            if (dragState.target === "caption") {
              updateCaptionStyle({ positionX: x, positionY: y });
            } else {
              updateCohostStyle({ positionX: x, positionY: y });
            }
          };

          const endDrag = (event) => {
            if (!dragState || dragState.pointerId !== event.pointerId) return;
            event.currentTarget.releasePointerCapture?.(event.pointerId);
            dragState = null;
          };

          const applySnapshot = (snapshot) => {
            if (!snapshot || typeof snapshot !== "object") return;
            if (editorMode && editorPlaceholder && !snapshot.committed && !snapshot.partial) {
              applyStyle(snapshot.style);
              return;
            }
            if (editorMode && (snapshot.committed || snapshot.partial)) {
              editorPlaceholder = false;
            }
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
            if (data.style) applyCohostStyle(data.style);
            const snap = data.snapshot;
            if (!snap) return;
            const nextTopic = typeof snap.topic === "string" ? snap.topic.trim() : "";
            if (currentTopic && nextTopic && currentTopic !== nextTopic) {
              previousTopics = [currentTopic, ...previousTopics.filter((topic) => topic !== currentTopic)]
                .slice(0, 3);
            }
            currentTopic = nextTopic;
            cohostTopic.textContent = currentTopic;
            cohostHistory.replaceChildren(...previousTopics.map((topic) => {
              const element = document.createElement("div");
              element.className = "cohost-history-title";
              element.textContent = topic;
              return element;
            }));
            cohostFields.forEach((field) => {
              field.hidden = !field.textContent;
            });
            const contentCount = cohostFields.filter((field) => !field.hidden).length;
            cohostCopy.dataset.contentCount = String(contentCount);
            const hasContent = Boolean(cohostTopic.textContent);
            cohostPanel.classList.toggle("has-content", hasContent);
            scheduleCohostFit();
          };

          const source = new EventSource("/events");
          source.addEventListener("open", () => { revision = -1; });
          source.addEventListener("transcript", (event) => {
            try { applySnapshot(JSON.parse(event.data)); } catch (_) {}
          });
          source.addEventListener("cohost", (event) => {
            try { applyCohost(JSON.parse(event.data)); } catch (_) {}
          });

          if (typeof ResizeObserver === "function") {
            new ResizeObserver(scheduleCohostFit).observe(cohostPanel);
          }
          window.addEventListener("resize", scheduleCohostFit);

          if (editorMode) {
            document.body.classList.add("editor-mode");
            viewport.addEventListener("pointerdown", (event) => beginDrag("caption", event));
            viewport.addEventListener("pointermove", moveDrag);
            viewport.addEventListener("pointerup", endDrag);
            viewport.addEventListener("pointercancel", endDrag);
            cohostPanel.addEventListener("pointerdown", (event) => beginDrag("cohost", event));
            cohostPanel.addEventListener("pointermove", moveDrag);
            cohostPanel.addEventListener("pointerup", endDrag);
            cohostPanel.addEventListener("pointercancel", endDrag);

            editorFont.addEventListener("input", () => {
              updateCaptionStyle({ fontSize: Number(editorFont.value) });
            });
            editorWidth.addEventListener("input", () => {
              updateCaptionStyle({ captionWidth: Number(editorWidth.value) / 100 });
            });
            editorLines.addEventListener("change", () => {
              updateCaptionStyle({ lineCount: Number(editorLines.value) });
            });
            editorAlignment.addEventListener("change", () => {
              updateCaptionStyle({ alignment: editorAlignment.value });
            });
            editorBackground.addEventListener("input", () => {
              updateCaptionStyle({ backgroundOpacity: Number(editorBackground.value) / 100 });
            });
            editorCohostWidth.addEventListener("input", () => {
              updateCohostStyle({ width: Number(editorCohostWidth.value) });
            });
            editorCohostHeight.addEventListener("input", () => {
              updateCohostStyle({ height: Number(editorCohostHeight.value) });
            });
            editorCohostFont.addEventListener("input", () => {
              updateCohostStyle({ fontSize: Number(editorCohostFont.value) });
            });
            editorCohostVisible.addEventListener("change", () => {
              updateCohostStyle({ visible: editorCohostVisible.checked });
            });

            // Keep the editor useful before the first live utterance or co-host
            // response arrives. Real SSE data replaces these placeholders.
            applySnapshot({
              revision: 0,
              state: "capturing",
              committed: "Live caption preview",
              partial: "and the next phrase",
              style: overlayStyle,
            });
            applyCohost({
              snapshot: {
                topic: "Co-host topic preview",
              },
              style: cohostStyle,
            });
            editorPlaceholder = true;
            syncEditorControls();

            fetch("/editor/state", { cache: "no-store" })
              .then((response) => response.ok ? response.json() : null)
              .then((state) => {
                if (!state) return;
                applyStyle(state.overlayStyle);
                applyCohostStyle(state.coHostStyle);
              })
              .catch(() => {});
          }
        })();
      </script>
    </body>
    </html>
    """#
}
