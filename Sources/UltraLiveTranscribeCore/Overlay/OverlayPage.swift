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
          z-index: 3;
        }

        body.editor-mode #cohost-panel {
          display: block;
          pointer-events: auto;
          cursor: grab;
          outline: 1px dashed rgba(86,217,160,0.82);
          outline-offset: 5px;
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

        /* Marks the moment the avatar hands a new question to the panel. */
        #cohost-panel.just-delivered {
          border-color: rgba(86,217,160,0.72);
          box-shadow: 0 0 0 2px rgba(86,217,160,0.30), 0 4px 22px rgba(0,0,0,0.55);
        }

        /* ── Co-host avatar ────────────────────────────────────────── */

        #avatar-layer {
          position: absolute;
          inset: 0;
          pointer-events: none;
          z-index: 4;
        }

        #avatar {
          position: absolute;
          left: 0;
          top: 0;
          width: 150px;
          height: 190px;
          display: none;
          will-change: transform;
        }

        #avatar.is-live {
          display: block;
        }

        #avatar-figure {
          position: absolute;
          inset: 0;
          filter: drop-shadow(0 7px 11px rgba(0,0,0,0.45));
        }

        #avatar-sprite {
          position: absolute;
          inset: 0;
          display: none;
          background-repeat: no-repeat;
          background-position: 0% 0%;
        }

        #avatar-sprite.is-live {
          display: block;
        }

        #avatar-vector {
          position: absolute;
          inset: 0;
          width: 100%;
          height: 100%;
          overflow: visible;
        }

        #avatar-vector.is-hidden {
          display: none;
        }

        #avatar-bubble {
          position: absolute;
          left: 50%;
          bottom: calc(100% - 6px);
          display: none;
          box-sizing: border-box;
          width: max-content;
          max-width: min(30vw, 46vh);
          padding: 0.5em 0.72em 0.56em;
          border: 1px solid rgba(255,255,255,0.15);
          border-radius: 0.62em;
          background: rgba(9,11,14,0.90);
          color: #fff;
          /* Scales with the canvas so it stays readable at 720p and 4K. */
          font-size: clamp(15px, 2vh, 30px);
          font-weight: 550;
          line-height: 1.34;
          letter-spacing: -0.005em;
          text-align: left;
          text-shadow: 0 1px 2px rgba(0,0,0,0.8);
          box-shadow: 0 8px 26px rgba(0,0,0,0.5);
          transform: translateX(-50%);
        }

        #avatar-bubble.is-live {
          display: block;
        }

        #avatar-bubble.to-left {
          transform: translateX(-88%);
        }

        #avatar-bubble.to-right {
          transform: translateX(-12%);
        }

        #avatar-bubble-tail {
          position: absolute;
          bottom: -6px;
          left: 50%;
          width: 11px;
          height: 11px;
          border-right: 1px solid rgba(255,255,255,0.15);
          border-bottom: 1px solid rgba(255,255,255,0.15);
          background: rgba(9,11,14,0.90);
          transform: translateX(-50%) rotate(45deg);
        }

        /* Highlight the thing the avatar is pointing at. */
        #avatar-marker {
          position: absolute;
          display: none;
          box-sizing: border-box;
          border: 2px dashed rgba(120,200,255,0.88);
          border-radius: 11px;
          box-shadow: 0 0 20px rgba(60,150,255,0.30);
        }

        #avatar-marker.is-live {
          display: block;
        }

        /* Occupied regions of the scene. Visible only in the editor. */
        .avatar-zone {
          position: absolute;
          display: none;
          box-sizing: border-box;
          border: 1px dashed rgba(255,196,86,0.85);
          border-radius: 7px;
          background: rgba(255,196,86,0.06);
        }

        body.editor-mode .avatar-zone {
          display: block;
          pointer-events: auto;
          cursor: grab;
        }

        body.editor-mode #avatar {
          pointer-events: auto;
          cursor: grab;
        }

        .avatar-zone-label {
          position: absolute;
          top: 5px;
          left: 7px;
          color: rgba(255,196,86,0.95);
          font: 700 10px/1 -apple-system, BlinkMacSystemFont, system-ui, sans-serif;
          letter-spacing: 0.12em;
        }

        .avatar-zone-grip {
          position: absolute;
          right: 0;
          bottom: 0;
          width: 15px;
          height: 15px;
          border-radius: 4px 0 7px 0;
          background: rgba(255,196,86,0.85);
          cursor: nwse-resize;
        }

      </style>
    </head>
    <body data-state="idle">
      <div id="editor-chrome" aria-label="OBS overlay editor">
        <span class="editor-title">OBS OVERLAY EDITOR</span>
        <span class="editor-help">Drag the caption, co-host panel, avatar, or amber chat/me zones.</span>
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
        <label class="editor-control">
          <input id="editor-cohost-visible" type="checkbox" checked>
          Co-host
        </label>
        <label class="editor-control">
          <input id="editor-avatar-enabled" type="checkbox">
          Avatar
        </label>
        <label class="editor-control">Avatar size
          <input id="editor-avatar-scale" type="range" min="40" max="200" step="5">
          <span class="editor-value" id="editor-avatar-scale-value"></span>
        </label>
      </div>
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
      <div id="avatar-layer" aria-hidden="true">
        <div id="avatar-marker"></div>
        <div class="avatar-zone" id="avatar-zone-chat">
          <span class="avatar-zone-label">CHAT</span>
          <span class="avatar-zone-grip" data-grip="chat"></span>
        </div>
        <div class="avatar-zone" id="avatar-zone-host">
          <span class="avatar-zone-label">ME</span>
          <span class="avatar-zone-grip" data-grip="host"></span>
        </div>
        <div id="avatar">
          <div id="avatar-bubble">
            <span id="avatar-bubble-text"></span>
            <span id="avatar-bubble-tail"></span>
          </div>
          <div id="avatar-figure">
            <div id="avatar-sprite"></div>
            <svg id="avatar-vector" viewBox="0 0 100 125" preserveAspectRatio="xMidYMax meet">
              <ellipse cx="50" cy="121" rx="25" ry="4" fill="rgba(0,0,0,0.30)"></ellipse>
              <g id="av-leg-left" transform="rotate(0 43 94)">
                <rect x="38" y="90" width="11" height="30" rx="5.5" fill="#1e88ea"></rect>
              </g>
              <g id="av-leg-right" transform="rotate(0 57 94)">
                <rect x="51" y="90" width="11" height="30" rx="5.5" fill="#1e88ea"></rect>
              </g>
              <g id="av-arm-left" transform="rotate(0 30 68)">
                <rect x="25" y="64" width="10" height="25" rx="5" fill="#1e88ea"></rect>
                <circle cx="30" cy="90" r="5.4" fill="#f0c396"></circle>
              </g>
              <g id="av-body">
                <rect x="31" y="60" width="38" height="38" rx="13" fill="#2a97ff"></rect>
                <rect x="43" y="60" width="14" height="31" rx="5" fill="#f2f5f9"></rect>
              </g>
              <g id="av-head" transform="rotate(0 50 50)">
                <circle cx="50" cy="43" r="29" fill="#2a97ff"></circle>
                <ellipse cx="50" cy="47" rx="20.5" ry="21" fill="#f0c396"></ellipse>
                <ellipse cx="50" cy="31" rx="19" ry="9.5" fill="#15171b"></ellipse>
                <path
                  d="M30 46 Q32 71 50 71 Q68 71 70 46 Q61 61 50 61 Q39 61 30 46 Z"
                  fill="#15171b"></path>
                <ellipse cx="42" cy="44" rx="2.7" ry="3.5" fill="#15171b"></ellipse>
                <ellipse cx="58" cy="44" rx="2.7" ry="3.5" fill="#15171b"></ellipse>
                <ellipse id="av-mouth" cx="50" cy="56" rx="4.4" ry="1.8" fill="#7c3f27"></ellipse>
              </g>
              <g id="av-arm-right" transform="rotate(0 70 68)">
                <rect x="65" y="64" width="10" height="25" rx="5" fill="#2a97ff"></rect>
                <circle cx="70" cy="90" r="5.4" fill="#f0c396"></circle>
              </g>
            </svg>
          </div>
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
          const cohostTopic = document.getElementById("cohost-topic");
          const cohostQuestion = document.getElementById("cohost-question");
          const avatarEl = document.getElementById("avatar");
          const avatarFigure = document.getElementById("avatar-figure");
          const avatarSprite = document.getElementById("avatar-sprite");
          const avatarVector = document.getElementById("avatar-vector");
          const avatarBubble = document.getElementById("avatar-bubble");
          const avatarBubbleText = document.getElementById("avatar-bubble-text");
          const avatarBubbleTail = document.getElementById("avatar-bubble-tail");
          const avatarMarker = document.getElementById("avatar-marker");
          const avatarZoneElements = {
            chat: document.getElementById("avatar-zone-chat"),
            host: document.getElementById("avatar-zone-host"),
          };
          const avatarLimbs = {
            armLeft: document.getElementById("av-arm-left"),
            armRight: document.getElementById("av-arm-right"),
            legLeft: document.getElementById("av-leg-left"),
            legRight: document.getElementById("av-leg-right"),
            head: document.getElementById("av-head"),
            mouth: document.getElementById("av-mouth"),
          };
          const editorMode = new URLSearchParams(window.location.search).get("edit") === "1";
          const editorFont = document.getElementById("editor-font");
          const editorFontValue = document.getElementById("editor-font-value");
          const editorWidth = document.getElementById("editor-width");
          const editorWidthValue = document.getElementById("editor-width-value");
          const editorLines = document.getElementById("editor-lines");
          const editorAlignment = document.getElementById("editor-alignment");
          const editorBackground = document.getElementById("editor-background");
          const editorBackgroundValue = document.getElementById("editor-background-value");
          const editorCohostVisible = document.getElementById("editor-cohost-visible");
          const editorAvatarEnabled = document.getElementById("editor-avatar-enabled");
          const editorAvatarScale = document.getElementById("editor-avatar-scale");
          const editorAvatarScaleValue = document.getElementById("editor-avatar-scale-value");
          let revision = -1;
          let committedWords = [];
          let partialWords = [];
          let editorPlaceholder = false;
          let overlayStyle = {
            lineCount: 2,
            fontSize: 60,
            alignment: "center",
            backgroundOpacity: 0,
            positionX: 0.5,
            positionY: 0.94,
            captionWidth: 0.70,
          };
          let cohostStyle = { positionX: 0.02, positionY: 0.72, visible: true };
          let avatarStyle = {
            enabled: false,
            placement: "auto",
            homeX: 0.86,
            homeY: 0.74,
            scale: 1,
            frameRate: 12,
            speechBubbles: true,
            deliversToPanel: true,
            gestures: true,
            chatZone: { x: 0.01, y: 0.05, width: 0.19, height: 0.5, enabled: true },
            hostZone: { x: 0.02, y: 0.58, width: 0.24, height: 0.38, enabled: true },
            sheet: null,
          };
          // Foot position, movement target, and current behavior of the avatar.
          // Everything is kept in canvas fractions so a scene survives a
          // resolution change, and is converted to pixels only when drawing.
          const avatar = {
            x: 0.86,
            y: 0.74,
            targetX: 0.86,
            targetY: 0.74,
            facing: 1,
            phase: "idle",
            phaseUntil: 0,
            pose: "idle",
            poseFrame: 0,
            lastPoseAt: 0,
            lastTickAt: 0,
            lastDrawAt: 0,
            lastPlacementAt: 0,
            lastGestureAt: 0,
            deliveredAt: 0,
            arrivedAt: 0,
            layoutSignature: "",
          };
          let sheetAspect = 0.8;
          let sheetReady = false;
          let sheetSignature = "";
          let pendingCoHost = null;
          let avatarLoopHandle = 0;
          let dragState = null;
          let editorFrame = 0;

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
            editorCohostVisible.checked = cohostStyle.visible !== false;
            editorAvatarEnabled.checked = avatarStyle.enabled === true;
            editorAvatarScale.value = String(Math.round(avatarStyle.scale * 100));
            editorAvatarScaleValue.textContent = `${Math.round(avatarStyle.scale * 100)}%`;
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
            document.documentElement.style.setProperty("--cohost-x", String(x));
            document.documentElement.style.setProperty("--cohost-y", String(y));
            document.documentElement.style.setProperty("--cohost-visible", style.visible === false ? "0" : "1");
            syncEditorControls();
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

          const publishEditorStyle = (target) => {
            if (!editorMode) return;
            const params = new URLSearchParams();
            if (target === "caption") {
              params.set("target", "caption");
              params.set("x", String(overlayStyle.positionX));
              params.set("y", String(overlayStyle.positionY));
              params.set("width", String(overlayStyle.captionWidth));
              params.set("lines", String(overlayStyle.lineCount));
              params.set("font", String(overlayStyle.fontSize));
              params.set("alignment", String(overlayStyle.alignment));
              params.set("background", String(overlayStyle.backgroundOpacity));
            } else if (target === "cohost") {
              params.set("target", "cohost");
              params.set("x", String(cohostStyle.positionX));
              params.set("y", String(cohostStyle.positionY));
              params.set("visible", cohostStyle.visible === false ? "false" : "true");
            } else if (target === "avatar") {
              params.set("target", "avatar");
              params.set("x", String(avatarStyle.homeX));
              params.set("y", String(avatarStyle.homeY));
              params.set("scale", String(avatarStyle.scale));
              params.set("enabled", avatarStyle.enabled === true ? "true" : "false");
              params.set("placement", String(avatarStyle.placement));
            } else if (target === "zone-chat" || target === "zone-host") {
              const name = target === "zone-chat" ? "chat" : "host";
              const zone = name === "chat" ? avatarStyle.chatZone : avatarStyle.hostZone;
              params.set("target", "avatar");
              params.set("zone", name);
              params.set("x", String(zone.x));
              params.set("y", String(zone.y));
              params.set("w", String(zone.width));
              params.set("h", String(zone.height));
              params.set("enabled", zone.enabled === false ? "false" : "true");
            } else {
              return;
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
              publishEditorStyle(target);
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

          const beginDrag = (target, event, mode) => {
            if (!editorMode) return;
            event.preventDefault();
            event.stopPropagation();
            const point = fractionFromPointer(event);
            let originX = 0;
            let originY = 0;
            if (target === "caption") {
              originX = overlayStyle.positionX;
              originY = overlayStyle.positionY;
            } else if (target === "cohost") {
              originX = cohostStyle.positionX;
              originY = cohostStyle.positionY;
            } else if (target === "avatar") {
              originX = avatar.x;
              originY = avatar.y;
            } else {
              const zone = target === "zone-chat" ? avatarStyle.chatZone : avatarStyle.hostZone;
              originX = mode === "resize" ? zone.x + zone.width : zone.x;
              originY = mode === "resize" ? zone.y + zone.height : zone.y;
            }
            dragState = {
              target,
              mode: mode === "resize" ? "resize" : "move",
              pointerId: event.pointerId,
              offsetX: point.x - originX,
              offsetY: point.y - originY,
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
            } else if (dragState.target === "cohost") {
              updateCohostStyle({ positionX: x, positionY: y });
            } else if (dragState.target === "avatar") {
              avatar.x = x;
              avatar.y = y;
              avatar.targetX = x;
              avatar.targetY = y;
              setPhase("idle", window.performance.now(), 0);
              // Parking the avatar by hand is an explicit choice of spot.
              updateAvatarStyle({ homeX: x, homeY: y, placement: "fixed" });
            } else if (dragState.target === "zone-chat" || dragState.target === "zone-host") {
              const name = dragState.target === "zone-chat" ? "chat" : "host";
              const zone = name === "chat" ? avatarStyle.chatZone : avatarStyle.hostZone;
              const changes = dragState.mode === "resize"
                ? {
                    width: clampNumber(x - zone.x, 0.03, 1, zone.width),
                    height: clampNumber(y - zone.y, 0.03, 1, zone.height),
                  }
                : { x, y };
              updateZoneStyle(name, changes);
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

          const writeCoHost = (snapshot) => {
            cohostTopic.textContent = snapshot.topic;
            cohostQuestion.textContent = snapshot.question;
            cohostPanel.classList.add("has-content");
          };

          // ── Co-host avatar ─────────────────────────────────────────
          //
          // The avatar is a small state machine driven by one throttled
          // requestAnimationFrame loop. It only runs while the avatar is
          // enabled, so an overlay without an avatar stays completely static.

          const avatarActive = () => avatarStyle.enabled === true || editorMode;

          const avatarPixelSize = () => {
            const height = window.innerHeight * 0.24 * clampNumber(avatarStyle.scale, 0.4, 2, 1);
            const aspect = sheetReady ? clampNumber(sheetAspect, 0.3, 3, 0.8) : 0.8;
            return { width: height * aspect, height: height };
          };

          const avatarFractionSize = () => {
            const size = avatarPixelSize();
            return {
              width: size.width / Math.max(1, window.innerWidth),
              height: size.height / Math.max(1, window.innerHeight),
            };
          };

          const avatarBoxAt = (x, y) => {
            const size = avatarFractionSize();
            return {
              x: x - size.width / 2,
              y: y - size.height,
              w: size.width,
              h: size.height,
            };
          };

          const rectFromElement = (element) => {
            const bounds = element.getBoundingClientRect();
            if (bounds.width <= 0 || bounds.height <= 0) return null;
            return {
              x: bounds.left / Math.max(1, window.innerWidth),
              y: bounds.top / Math.max(1, window.innerHeight),
              w: bounds.width / Math.max(1, window.innerWidth),
              h: bounds.height / Math.max(1, window.innerHeight),
            };
          };

          const zoneRect = (zone) => ({
            x: clampNumber(zone.x, 0, 1, 0),
            y: clampNumber(zone.y, 0, 1, 0),
            w: clampNumber(zone.width, 0.03, 1, 0.2),
            h: clampNumber(zone.height, 0.03, 1, 0.3),
          });

          const panelRect = () => (
            cohostPanel.classList.contains("has-content") || editorMode
              ? rectFromElement(cohostPanel)
              : null
          );

          /// Where the panel is, or where it is about to be. The panel is not in
          /// the layout until its first question lands, so the walk for that
          /// first delivery is aimed at its resting place instead.
          const panelTargetRect = () => {
            const measured = panelRect();
            if (measured) return measured;
            const width = Math.min(300, window.innerWidth * 0.36)
              / Math.max(1, window.innerWidth);
            return {
              x: clampNumber(cohostStyle.positionX, 0, 1, 0.02),
              y: clampNumber(cohostStyle.positionY, 0, 1, 0.72),
              w: width,
              h: 118 / Math.max(1, window.innerHeight),
            };
          };

          /// Everything already using space in the scene: the caption box, the
          /// co-host panel, and the chat/facecam zones the user marked out.
          const occupiedRects = () => {
            const rects = [];
            const caption = rectFromElement(viewport);
            if (caption) rects.push(caption);
            const panel = panelRect();
            if (panel) rects.push(panel);
            if (avatarStyle.chatZone && avatarStyle.chatZone.enabled !== false) {
              rects.push(zoneRect(avatarStyle.chatZone));
            }
            if (avatarStyle.hostZone && avatarStyle.hostZone.enabled !== false) {
              rects.push(zoneRect(avatarStyle.hostZone));
            }
            return rects;
          };

          const overlapArea = (a, b) => (
            Math.max(0, Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x))
            * Math.max(0, Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y))
          );

          const rectGap = (a, b) => {
            const dx = Math.max(b.x - (a.x + a.w), a.x - (b.x + b.w), 0);
            const dy = Math.max(b.y - (a.y + a.h), a.y - (b.y + b.h), 0);
            return Math.sqrt(dx * dx + dy * dy);
          };

          const standingSpotBeside = (rect) => {
            const size = avatarFractionSize();
            const toRight = rect.x + rect.w + size.width * 0.62;
            const toLeft = rect.x - size.width * 0.62;
            const x = toRight + size.width / 2 <= 0.98 ? toRight : toLeft;
            return {
              x: clampNumber(x, size.width / 2 + 0.02, 1 - size.width / 2 - 0.02, 0.88),
              y: clampNumber(rect.y + rect.h, size.height + 0.03, 0.99, 0.9),
            };
          };

          const preferredAnchor = () => {
            if (avatarStyle.placement === "fixed") {
              return { x: avatarStyle.homeX, y: avatarStyle.homeY };
            }
            if (avatarStyle.placement === "chat" && avatarStyle.chatZone) {
              return standingSpotBeside(zoneRect(avatarStyle.chatZone));
            }
            if (avatarStyle.placement === "host" && avatarStyle.hostZone) {
              return standingSpotBeside(zoneRect(avatarStyle.hostZone));
            }
            if (avatarStyle.placement === "panel") {
              const panel = panelRect();
              if (panel) return standingSpotBeside(panel);
            }
            return null;
          };

          /// Scores a coarse grid of standing spots and returns the emptiest
          /// one, so the avatar ends up in real free space rather than on top
          /// of chat, the facecam, the captions, or its own panel.
          const pickSpot = () => {
            const rects = occupiedRects();
            const anchor = preferredAnchor();
            const size = avatarFractionSize();
            const minX = size.width / 2 + 0.02;
            const maxX = 1 - size.width / 2 - 0.02;
            const minY = Math.min(size.height + 0.03, 0.95);
            const maxY = 0.99;
            if (maxX <= minX || maxY <= minY) return null;

            let best = null;
            for (let column = 0; column <= 16; column += 1) {
              for (let row = 0; row <= 8; row += 1) {
                const x = minX + ((maxX - minX) * column) / 16;
                const y = minY + ((maxY - minY) * row) / 8;
                const box = avatarBoxAt(x, y);
                let nearest = 1;
                let score = 0;
                for (const rect of rects) {
                  score -= overlapArea(box, rect) * 1200;
                  nearest = Math.min(nearest, rectGap(box, rect));
                }
                score += Math.min(nearest, 0.18) * 40;
                // Standing on the floor of the frame reads better than floating.
                score -= Math.abs(y - 0.9) * 3;
                if (anchor) {
                  score -= Math.abs(x - anchor.x) * 26 + Math.abs(y - anchor.y) * 14;
                }
                // Stickiness: never trade a good spot for a marginally better one.
                score -= (Math.abs(x - avatar.x) + Math.abs(y - avatar.y)) * 1.5;
                if (!best || score > best.score) best = { x: x, y: y, score: score };
              }
            }
            return best;
          };

          const layoutSignature = () => {
            const parts = occupiedRects().map((rect) => (
              rect.x.toFixed(2) + "," + rect.y.toFixed(2) + ","
                + rect.w.toFixed(2) + "," + rect.h.toFixed(2)
            ));
            return parts.join("|") + "|" + String(avatarStyle.placement);
          };

          const setPhase = (phase, now, duration) => {
            avatar.phase = phase;
            avatar.phaseUntil = duration > 0 ? now + duration : 0;
          };

          const walkTowardSpot = (now, force) => {
            if (!avatarActive()) return;
            if (avatar.phase !== "idle" && avatar.phase !== "walking") return;
            if (avatarStyle.placement === "fixed") {
              avatar.targetX = clampNumber(avatarStyle.homeX, 0, 1, 0.86);
              avatar.targetY = clampNumber(avatarStyle.homeY, 0, 1, 0.74);
            } else {
              const spot = pickSpot();
              if (!spot) return;
              const travel = Math.abs(spot.x - avatar.x) + Math.abs(spot.y - avatar.y);
              if (!force && travel < 0.07) {
                avatar.lastPlacementAt = now;
                return;
              }
              avatar.targetX = spot.x;
              avatar.targetY = spot.y;
            }
            avatar.lastPlacementAt = now;
            setPhase("walking", now, 0);
          };

          const showBubble = (text) => {
            const trimmed = String(text).trim().slice(0, 240);
            if (!trimmed || avatarStyle.speechBubbles === false) return;
            avatarBubbleText.textContent = trimmed;
            avatarBubble.classList.remove("to-left");
            avatarBubble.classList.remove("to-right");
            let tailOffset = "50%";
            if (avatar.x > 0.72) {
              avatarBubble.classList.add("to-left");
              tailOffset = "88%";
            } else if (avatar.x < 0.28) {
              avatarBubble.classList.add("to-right");
              tailOffset = "12%";
            }
            avatarBubbleTail.style.left = tailOffset;
            avatarBubble.classList.add("is-live");
          };

          const hideBubble = () => {
            avatarBubble.classList.remove("is-live");
            avatarBubbleText.textContent = "";
          };

          const bubbleDuration = (text) => Math.min(15000, 4500 + text.length * 55);

          const pointAt = (rect, now) => {
            if (!rect) return;
            avatarMarker.style.left = (rect.x * 100).toFixed(2) + "%";
            avatarMarker.style.top = (rect.y * 100).toFixed(2) + "%";
            avatarMarker.style.width = (rect.w * 100).toFixed(2) + "%";
            avatarMarker.style.height = (rect.h * 100).toFixed(2) + "%";
            avatarMarker.classList.add("is-live");
            avatar.facing = rect.x + rect.w / 2 >= avatar.x ? 1 : -1;
            avatar.lastGestureAt = now;
            setPhase("pointing", now, 2400);
          };

          const maybeGesture = (now) => {
            if (avatarStyle.gestures === false) return;
            if (now - avatar.lastGestureAt < 26000) return;
            const capturing = document.body.dataset.state === "capturing"
              && transcript.dataset.empty === "false";
            const target = capturing ? rectFromElement(viewport) : panelRect();
            if (!target) {
              avatar.lastGestureAt = now;
              return;
            }
            pointAt(target, now);
          };

          /// Holds a fresh co-host result until the avatar has walked over and
          /// tapped the panel, so the panel visibly updates because of it.
          const beginDelivery = (snapshot, now) => {
            pendingCoHost = snapshot;
            avatar.arrivedAt = 0;
            hideBubble();
            const spot = standingSpotBeside(panelTargetRect());
            avatar.targetX = spot.x;
            avatar.targetY = spot.y;
            // Hard cap: a question is never held back for longer than this.
            setPhase("delivering", now, 5000);
          };

          const commitDelivery = (now) => {
            const snapshot = pendingCoHost;
            pendingCoHost = null;
            avatar.arrivedAt = 0;
            if (!snapshot) {
              setPhase("idle", now, 0);
              return;
            }
            writeCoHost(snapshot);
            cohostPanel.classList.add("just-delivered");
            avatar.deliveredAt = now;
            if (snapshot.question && avatarStyle.speechBubbles !== false) {
              showBubble(snapshot.question);
              setPhase("talking", now, bubbleDuration(snapshot.question));
              return;
            }
            setPhase("idle", now, 0);
          };

          const updateAvatar = (now) => {
            const elapsed = avatar.lastTickAt
              ? Math.min(0.25, (now - avatar.lastTickAt) / 1000)
              : 0;
            avatar.lastTickAt = now;

            const canMove = avatar.phase === "walking" || avatar.phase === "delivering";
            const dx = avatar.targetX - avatar.x;
            const dy = avatar.targetY - avatar.y;
            const distance = Math.sqrt(dx * dx + dy * dy);
            let moving = false;
            if (canMove && distance > 0.005) {
              moving = true;
              const step = Math.min(distance, 0.34 * elapsed);
              avatar.x += (dx / distance) * step;
              avatar.y += (dy / distance) * step;
              if (Math.abs(dx) > 0.012) avatar.facing = dx >= 0 ? 1 : -1;
            }

            if (avatar.deliveredAt && now - avatar.deliveredAt > 1600) {
              cohostPanel.classList.remove("just-delivered");
              avatar.deliveredAt = 0;
            }

            if (avatar.phase === "walking") {
              if (!moving) setPhase("idle", now, 0);
            } else if (avatar.phase === "delivering") {
              if (avatar.phaseUntil && now >= avatar.phaseUntil) {
                commitDelivery(now);
              } else if (!moving) {
                // Beat on arrival so the hand-off reads as a deliberate tap.
                if (!avatar.arrivedAt) avatar.arrivedAt = now;
                if (now - avatar.arrivedAt > 700) commitDelivery(now);
              }
            } else if (avatar.phase === "talking") {
              if (now >= avatar.phaseUntil) {
                hideBubble();
                setPhase("idle", now, 0);
                walkTowardSpot(now, true);
              }
            } else if (avatar.phase === "pointing") {
              if (now >= avatar.phaseUntil) {
                avatarMarker.classList.remove("is-live");
                setPhase("idle", now, 0);
              }
            } else {
              const signature = layoutSignature();
              if (signature !== avatar.layoutSignature) {
                avatar.layoutSignature = signature;
                walkTowardSpot(now, false);
              } else if (now - avatar.lastPlacementAt > 11000) {
                walkTowardSpot(now, false);
              }
              maybeGesture(now);
            }

            if (moving) {
              avatar.pose = "walk";
            } else if (avatar.phase === "talking") {
              avatar.pose = "talk";
            } else if (avatar.phase === "pointing") {
              avatar.pose = "point";
            } else if (avatar.phase === "delivering") {
              avatar.pose = "approve";
            } else {
              avatar.pose = "idle";
            }
            return moving;
          };

          const applySpriteFrame = () => {
            const sheet = avatarStyle.sheet;
            if (!sheet || !sheetReady) return;
            const columns = Math.max(1, Math.round(sheet.columns));
            const rows = Math.max(1, Math.round(sheet.rows));
            const poses = sheet.poses || {};
            const frames = poses[avatar.pose] || poses.idle || [0];
            const index = frames[avatar.poseFrame % frames.length];
            const column = index % columns;
            const row = Math.floor(index / columns);
            avatarSprite.style.backgroundSize = (columns * 100) + "% " + (rows * 100) + "%";
            avatarSprite.style.backgroundPosition =
              (columns > 1 ? (column / (columns - 1)) * 100 : 0) + "% "
              + (rows > 1 ? (row / (rows - 1)) * 100 : 0) + "%";
          };

          const setLimb = (limb, degrees, cx, cy) => {
            if (limb) limb.setAttribute("transform", "rotate(" + degrees.toFixed(1) + " " + cx + " " + cy + ")");
          };

          /// Poses the built-in vector stand-in used until a sprite sheet is set.
          const poseVector = (now, moving) => {
            const sway = Math.sin(now / 900) * 3;
            if (moving) {
              const swing = Math.sin(now / 135) * 26;
              setLimb(avatarLimbs.legLeft, swing, 43, 94);
              setLimb(avatarLimbs.legRight, -swing, 57, 94);
              setLimb(avatarLimbs.armLeft, -swing * 0.7, 30, 68);
              setLimb(avatarLimbs.armRight, swing * 0.7, 70, 68);
              setLimb(avatarLimbs.head, Math.sin(now / 270) * 2, 50, 50);
            } else {
              setLimb(avatarLimbs.legLeft, 0, 43, 94);
              setLimb(avatarLimbs.legRight, 0, 57, 94);
              setLimb(avatarLimbs.head, sway * 0.6, 50, 50);
              if (avatar.pose === "point") {
                setLimb(avatarLimbs.armRight, -108, 70, 68);
                setLimb(avatarLimbs.armLeft, sway, 30, 68);
              } else if (avatar.pose === "approve") {
                setLimb(avatarLimbs.armRight, -46 + Math.sin(now / 160) * 14, 70, 68);
                setLimb(avatarLimbs.armLeft, sway, 30, 68);
              } else if (avatar.pose === "talk") {
                setLimb(avatarLimbs.armRight, -22 + Math.sin(now / 420) * 12, 70, 68);
                setLimb(avatarLimbs.armLeft, -sway * 1.4, 30, 68);
              } else {
                setLimb(avatarLimbs.armRight, sway, 70, 68);
                setLimb(avatarLimbs.armLeft, -sway, 30, 68);
              }
            }
            if (avatarLimbs.mouth) {
              const open = avatar.pose === "talk"
                ? 1.8 + Math.abs(Math.sin(now / 170)) * 2.6
                : 1.8;
              avatarLimbs.mouth.setAttribute("ry", open.toFixed(2));
            }
          };

          const renderAvatar = (now, moving) => {
            const size = avatarPixelSize();
            avatarEl.style.width = size.width.toFixed(1) + "px";
            avatarEl.style.height = size.height.toFixed(1) + "px";
            const bob = moving
              ? -Math.abs(Math.sin(now / 135)) * 3
              : Math.sin(now / 900) * 1.6;
            const left = avatar.x * window.innerWidth - size.width / 2;
            const top = avatar.y * window.innerHeight - size.height + bob;
            avatarEl.style.transform =
              "translate(" + left.toFixed(1) + "px, " + top.toFixed(1) + "px)";
            avatarFigure.style.transform = avatar.facing < 0 ? "scaleX(-1)" : "scaleX(1)";
            if (avatarStyle.sheet && sheetReady) {
              applySpriteFrame();
            } else {
              poseVector(now, moving);
            }
          };

          const avatarTick = (now) => {
            avatarLoopHandle = window.requestAnimationFrame(avatarTick);
            const interval = 1000 / clampNumber(avatarStyle.frameRate, 4, 30, 12);
            if (now - avatar.lastDrawAt < interval) return;
            avatar.lastDrawAt = now;
            const previousPose = avatar.pose;
            const moving = updateAvatar(now);
            if (avatar.pose === previousPose) {
              avatar.poseFrame += 1;
            } else {
              avatar.poseFrame = 0;
            }
            renderAvatar(now, moving);
          };

          const startAvatarLoop = () => {
            if (avatarLoopHandle) return;
            avatar.lastTickAt = 0;
            // Give the first gesture its full cooldown instead of firing one
            // the moment the avatar appears.
            avatar.lastGestureAt = window.performance.now();
            // Place the avatar before the first frame so it never flashes at
            // the top-left corner while the loop spins up.
            renderAvatar(window.performance.now(), false);
            avatarLoopHandle = window.requestAnimationFrame(avatarTick);
          };

          const stopAvatarLoop = () => {
            if (!avatarLoopHandle) return;
            window.cancelAnimationFrame(avatarLoopHandle);
            avatarLoopHandle = 0;
          };

          const loadSheet = (sheet) => {
            const signature = sheet
              ? String(sheet.revision) + ":" + String(sheet.columns) + "x" + String(sheet.rows)
              : "";
            if (signature === sheetSignature) return;
            sheetSignature = signature;
            sheetReady = false;
            avatarSprite.classList.remove("is-live");
            avatarVector.classList.remove("is-hidden");
            if (!sheet) {
              avatarSprite.style.backgroundImage = "none";
              return;
            }
            const source = "/avatar/sheet?v=" + encodeURIComponent(String(sheet.revision));
            const image = new Image();
            image.addEventListener("load", () => {
              if (sheetSignature !== signature) return;
              const columns = Math.max(1, Math.round(sheet.columns));
              const rows = Math.max(1, Math.round(sheet.rows));
              sheetAspect = (image.naturalWidth / columns)
                / Math.max(1, image.naturalHeight / rows);
              sheetReady = true;
              avatarSprite.style.backgroundImage = "url(\"" + source + "\")";
              avatarSprite.classList.add("is-live");
              avatarVector.classList.add("is-hidden");
              applySpriteFrame();
            });
            // A missing or unreadable sheet simply leaves the vector avatar up.
            image.addEventListener("error", () => {
              if (sheetSignature !== signature) return;
              sheetReady = false;
            });
            image.src = source;
          };

          const renderZones = () => {
            const zones = { chat: avatarStyle.chatZone, host: avatarStyle.hostZone };
            ["chat", "host"].forEach((name) => {
              const element = avatarZoneElements[name];
              const zone = zones[name];
              if (!element || !zone) return;
              const rect = zoneRect(zone);
              element.style.left = (rect.x * 100).toFixed(2) + "%";
              element.style.top = (rect.y * 100).toFixed(2) + "%";
              element.style.width = (rect.w * 100).toFixed(2) + "%";
              element.style.height = (rect.h * 100).toFixed(2) + "%";
            });
          };

          const applyAvatarStyle = (style) => {
            if (!style || typeof style !== "object") return;
            avatarStyle = {
              ...avatarStyle,
              ...style,
              chatZone: { ...avatarStyle.chatZone, ...(style.chatZone || {}) },
              hostZone: { ...avatarStyle.hostZone, ...(style.hostZone || {}) },
            };
            avatarStyle.scale = clampNumber(avatarStyle.scale, 0.4, 2, 1);
            avatarStyle.frameRate = clampNumber(avatarStyle.frameRate, 4, 30, 12);
            avatarStyle.homeX = clampNumber(avatarStyle.homeX, 0, 1, 0.86);
            avatarStyle.homeY = clampNumber(avatarStyle.homeY, 0, 1, 0.74);
            loadSheet(avatarStyle.sheet || null);
            renderZones();
            syncEditorControls();
            if (avatarActive()) {
              avatarEl.classList.add("is-live");
              startAvatarLoop();
              if (!dragState) walkTowardSpot(window.performance.now(), true);
            } else {
              avatarEl.classList.remove("is-live");
              avatarMarker.classList.remove("is-live");
              hideBubble();
              stopAvatarLoop();
            }
          };

          const updateAvatarStyle = (changes) => {
            applyAvatarStyle({ ...avatarStyle, ...changes });
            scheduleEditorUpdate("avatar");
          };

          const updateZoneStyle = (name, changes) => {
            const key = name === "chat" ? "chatZone" : "hostZone";
            avatarStyle = {
              ...avatarStyle,
              [key]: { ...avatarStyle[key], ...changes },
            };
            renderZones();
            scheduleEditorUpdate(name === "chat" ? "zone-chat" : "zone-host");
          };

          const applyCohost = (data) => {
            if (!data || typeof data !== "object") return;
            const snap = data.snapshot;
            if (!snap) return;
            applyCohostStyle(data.style);
            const next = {
              topic: typeof snap.topic === "string" ? snap.topic : "",
              question: typeof snap.question === "string" ? snap.question : "",
            };
            const now = window.performance.now();
            const avatarDelivers = avatarStyle.enabled === true
              && !editorMode
              && avatarStyle.deliversToPanel !== false
              && cohostStyle.visible !== false;
            if (avatarDelivers) {
              beginDelivery(next, now);
              return;
            }
            writeCoHost(next);
            if (avatarStyle.enabled === true && !editorMode && next.question) {
              showBubble(next.question);
              setPhase("talking", now, bubbleDuration(next.question));
            }
          };

          const source = new EventSource("/events");
          source.addEventListener("open", () => { revision = -1; });
          source.addEventListener("transcript", (event) => {
            try { applySnapshot(JSON.parse(event.data)); } catch (_) {}
          });
          source.addEventListener("cohost", (event) => {
            try { applyCohost(JSON.parse(event.data)); } catch (_) {}
          });
          source.addEventListener("avatar", (event) => {
            try { applyAvatarStyle(JSON.parse(event.data)); } catch (_) {}
          });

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
            editorCohostVisible.addEventListener("change", () => {
              updateCohostStyle({ visible: editorCohostVisible.checked });
            });

            avatarEl.addEventListener("pointerdown", (event) => beginDrag("avatar", event));
            avatarEl.addEventListener("pointermove", moveDrag);
            avatarEl.addEventListener("pointerup", endDrag);
            avatarEl.addEventListener("pointercancel", endDrag);
            ["chat", "host"].forEach((name) => {
              const element = avatarZoneElements[name];
              if (!element) return;
              const target = name === "chat" ? "zone-chat" : "zone-host";
              const grip = element.querySelector(".avatar-zone-grip");
              element.addEventListener("pointerdown", (event) => {
                beginDrag(target, event, event.target === grip ? "resize" : "move");
              });
              element.addEventListener("pointermove", moveDrag);
              element.addEventListener("pointerup", endDrag);
              element.addEventListener("pointercancel", endDrag);
            });
            editorAvatarEnabled.addEventListener("change", () => {
              updateAvatarStyle({ enabled: editorAvatarEnabled.checked });
            });
            editorAvatarScale.addEventListener("input", () => {
              updateAvatarStyle({ scale: Number(editorAvatarScale.value) / 100 });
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
                question: "This is where the next audience question will appear.",
              },
              style: cohostStyle,
            });
            editorPlaceholder = true;
            applyAvatarStyle(avatarStyle);
            syncEditorControls();
          }

          if (!editorMode) {
            renderZones();
          }
        })();
      </script>
    </body>
    </html>
    """#
}
