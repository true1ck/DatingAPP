// Original drawings for the store screenshots: invented people, a cafe and an
// event picture, built from shapes here. No photograph and no real person.

const W = 1080;
const H = 1350;

/** A repeatable stream of numbers in [0, 1), so that a picture never changes. */
function random(seed) {
  let s = seed >>> 0;
  return () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = Math.imul(s ^ (s >>> 15), 1 | s);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** `colour` mixed towards white (k > 0) or black (k < 0). */
function shade(colour, k) {
  const n = parseInt(colour.slice(1), 16);
  const to = k > 0 ? 255 : 0;
  const mix = (c) => Math.round(c + (to - c) * Math.abs(k));
  const [r, g, b] = [n >> 16, (n >> 8) & 255, n & 255].map(mix);
  return `#${((r << 16) | (g << 8) | b).toString(16).padStart(6, "0")}`;
}

const linear = (id, stops, [x1, y1, x2, y2] = [0, 0, 0, 1]) =>
  `<linearGradient id="${id}" x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}">${stops
    .map(([at, colour, opacity = 1]) => `<stop offset="${at}" stop-color="${colour}" stop-opacity="${opacity}"/>`)
    .join("")}</linearGradient>`;

const radial = (id, stops) =>
  `<radialGradient id="${id}">${stops
    .map(([at, colour, opacity = 1]) => `<stop offset="${at}" stop-color="${colour}" stop-opacity="${opacity}"/>`)
    .join("")}</radialGradient>`;

const grain = `<filter id="grain" x="0" y="0" width="100%" height="100%">
  <feTurbulence type="fractalNoise" baseFrequency="0.9" numOctaves="2" seed="7" stitchTiles="stitch"/>
  <feColorMatrix type="matrix" values="0 0 0 0 0.5  0 0 0 0 0.5  0 0 0 0 0.5  1.4 0 0 0 -0.25"/></filter>`;

const blur = (id, by) =>
  `<filter id="${id}" x="-60%" y="-60%" width="220%" height="220%"><feGaussianBlur stdDeviation="${by}"/></filter>`;

// ---- Backgrounds -----------------------------------------------------------

function bokeh(rand, colours, count, [top, bottom], sizes = [20, 80]) {
  let out = "";
  for (let i = 0; i < count; i++) {
    const r = sizes[0] + rand() * (sizes[1] - sizes[0]);
    out += `<circle cx="${rand() * W}" cy="${top + rand() * (bottom - top)}" r="${r}" fill="${
      colours[Math.floor(rand() * colours.length)]
    }" opacity="${0.18 + rand() * 0.42}" filter="url(#b14)"/>`;
  }
  return out;
}

function leaves(rand, colour, count, [x0, x1], [y0, y1]) {
  let out = "";
  for (let i = 0; i < count; i++) {
    const x = x0 + rand() * (x1 - x0);
    const y = y0 + rand() * (y1 - y0);
    const size = 26 + rand() * 46;
    out += `<ellipse cx="${x}" cy="${y}" rx="${size}" ry="${size * 0.46}" fill="${shade(colour, (rand() - 0.55) * 0.45)}"
      transform="rotate(${rand() * 180} ${x} ${y})" opacity="${0.75 + rand() * 0.25}"/>`;
  }
  return out;
}

const backgrounds = {
  // A plain wall with a warm light on it.
  wall: ({ top, bottom }, rand) => `
    <rect width="${W}" height="${H}" fill="url(#bg)"/>
    <circle cx="820" cy="300" r="430" fill="url(#glow)"/>
    ${bokeh(rand, [shade(top, 0.45), "#ffd9a8"], 9, [40, 760], [24, 70])}`,
  park: ({ top }, rand) => `
    <rect width="${W}" height="${H}" fill="url(#bg)"/>
    <circle cx="240" cy="220" r="360" fill="url(#glow)"/>
    <g filter="url(#b14)">
      <path d="M0 760 C200 660 380 700 540 740 C760 660 940 620 1080 700 V1350 H0Z" fill="${shade(top, -0.45)}"/>
      ${leaves(rand, "#4f7a44", 110, [-60, 360], [-40, 620])}
      ${leaves(rand, "#3f6a3d", 90, [760, 1140], [-40, 720])}
    </g>
    ${bokeh(rand, ["#fff0c9", "#d9ecb0"], 14, [60, 700], [14, 46])}`,
  cafe: ({ top }, rand) => `
    <rect width="${W}" height="${H}" fill="url(#bg)"/>
    <g filter="url(#b8)">
      <rect x="60" y="90" width="430" height="640" rx="210" fill="#f7c98a" opacity="0.85"/>
      <path d="M275 90V730M60 420H490" stroke="${shade(top, -0.35)}" stroke-width="18"/>
      <rect x="640" y="250" width="500" height="34" fill="${shade(top, -0.45)}"/>
      <rect x="640" y="520" width="500" height="34" fill="${shade(top, -0.45)}"/>
      ${[0, 1, 2, 3, 4]
        .map((i) => `<rect x="${690 + i * 82}" y="${180 - (i % 2) * 26}" width="52" height="${70 + (i % 2) * 26}" rx="10"
            fill="${["#d9573a", "#e8d9c0", "#6f8f7a", "#e2a54e", "#8a5a6e"][i]}"/>
          <rect x="${700 + i * 82}" y="452" width="48" height="68" rx="22"
            fill="${["#e8d9c0", "#6f8f7a", "#d9573a", "#e8d9c0", "#e2a54e"][i]}"/>`)
        .join("")}
    </g>
    ${[180, 540, 900]
      .map((x, i) => `<path d="M${x} 0V${70 + i * 26}" stroke="#20120e" stroke-width="5"/>
        <circle cx="${x}" cy="${100 + i * 26}" r="120" fill="url(#lamp)"/>
        <circle cx="${x}" cy="${96 + i * 26}" r="26" fill="#ffe4ae"/>`)
      .join("")}
    ${bokeh(rand, ["#ffd48a", "#ff9a4a"], 10, [60, 640], [10, 34])}`,
  sea: ({ top, bottom }, rand) => `
    <rect width="${W}" height="${H}" fill="url(#bg)"/>
    <circle cx="790" cy="540" r="300" fill="url(#glow)"/>
    <circle cx="790" cy="560" r="92" fill="#ffd9a0"/>
    <rect y="640" width="${W}" height="710" fill="url(#water)"/>
    ${Array.from({ length: 46 }, () => {
      const y = 660 + rand() * 360;
      const x = 560 + rand() * 440;
      return `<rect x="${x}" y="${y}" width="${20 + rand() * 90}" height="5" rx="2.5" fill="#ffe2b0" opacity="${0.15 + rand() * 0.45}"/>`;
    }).join("")}
    <path d="M0 700 C120 640 240 650 380 700 L0 720Z" fill="${shade(bottom, -0.55)}"/>`,
  hills: ({ top }) => `
    <rect width="${W}" height="${H}" fill="url(#bg)"/>
    <circle cx="250" cy="330" r="340" fill="url(#glow)"/>
    <path d="M0 720 L220 470 L390 640 L640 380 L900 640 L1080 520 V1350 H0Z" fill="#7a8fa6" opacity="0.75"/>
    <path d="M0 830 C170 690 330 760 470 800 C650 620 870 700 1080 790 V1350 H0Z" fill="#4f6b62"/>
    <path d="M0 990 C260 850 520 950 700 970 C860 870 1000 900 1080 920 V1350 H0Z" fill="#2f4a3f"/>`,
};

// ---- People ----------------------------------------------------------------

const HEAD =
  "M350 548 C350 362 430 276 540 276 C650 276 730 362 730 548 C730 660 706 742 652 806 C614 850 578 874 540 874 C502 874 466 850 428 806 C374 742 350 660 350 548Z";

function eye(cx, person) {
  const lid = `M${cx - 40} 590 Q${cx} ${person.eyes === "soft" ? 556 : 548} ${cx + 40} 588`;
  return `
    <path d="M${cx - 40} 590 Q${cx} 550 ${cx + 40} 588 Q${cx} 618 ${cx - 40} 590Z" fill="#fbf4ee"/>
    <circle cx="${cx + 2}" cy="585" r="18" fill="${person.iris}"/>
    <circle cx="${cx + 2}" cy="585" r="9" fill="#120c0a"/>
    <circle cx="${cx + 9}" cy="579" r="4.5" fill="#fff"/>
    <path d="${lid}" fill="none" stroke="#241510" stroke-width="${person.lashes ? 9 : 6}" stroke-linecap="round"/>
    <path d="M${cx - 34} 544 Q${cx} 524 ${cx + 38} 542" fill="none" stroke="${shade(person.skin, -0.28)}" stroke-width="4" opacity="0.5"/>`;
}

function brow(cx, side, person) {
  const inner = side < 0 ? cx + 44 : cx - 44;
  const outer = side < 0 ? cx - 46 : cx + 46;
  return `<path d="M${outer} 532 Q${cx} ${500 + (person.brows === "flat" ? 10 : 0)} ${inner} 522" fill="none"
    stroke="${shade(person.hair, -0.1)}" stroke-width="${person.brows === "thick" ? 17 : 12}" stroke-linecap="round"/>`;
}

function face(person) {
  const skinDark = shade(person.skin, -0.22);
  return `
    <ellipse cx="350" cy="600" rx="34" ry="54" fill="${person.skin}"/>
    <ellipse cx="730" cy="600" rx="34" ry="54" fill="${shade(person.skin, -0.1)}"/>
    <path d="M338 578 Q362 596 346 628" fill="none" stroke="${skinDark}" stroke-width="6" stroke-linecap="round"/>
    <path d="M742 578 Q718 596 734 628" fill="none" stroke="${skinDark}" stroke-width="6" stroke-linecap="round"/>
    <path d="${HEAD}" fill="${person.skin}"/>
    <path d="${HEAD}" fill="url(#side)"/>
    <ellipse cx="432" cy="668" rx="62" ry="42" fill="url(#blush)"/>
    <ellipse cx="648" cy="668" rx="62" ry="42" fill="url(#blush)"/>
    ${brow(458, -1, person)}${brow(622, 1, person)}
    ${eye(458, person)}${eye(622, person)}
    <path d="M548 592 C550 634 566 668 570 682 C566 698 548 702 536 698" fill="none" stroke="${skinDark}" stroke-width="7" stroke-linecap="round" opacity="0.75"/>
    <path d="M506 690 Q516 702 530 698" fill="none" stroke="${skinDark}" stroke-width="6" stroke-linecap="round" opacity="0.6"/>
    ${mouth(person)}`;
}

function mouth(person) {
  const lip = person.lip;
  if (person.smile === "open") {
    return `
      <path d="M470 746 Q540 762 610 744 Q590 816 540 818 Q490 816 470 746Z" fill="#5a1f1c"/>
      <path d="M482 752 Q540 768 600 750 Q592 772 540 776 Q490 774 482 752Z" fill="#fff6ee"/>
      <path d="M470 746 Q540 762 610 744" fill="none" stroke="${lip}" stroke-width="10" stroke-linecap="round"/>
      <path d="M492 798 Q540 830 590 796" fill="none" stroke="${lip}" stroke-width="14" stroke-linecap="round"/>`;
  }
  return `
    <path d="M478 756 Q510 742 528 748 Q540 756 552 748 Q572 742 604 754 Q574 768 540 768 Q506 768 478 756Z" fill="${shade(lip, -0.12)}"/>
    <path d="M482 758 Q540 778 600 756 Q578 798 540 798 Q504 798 482 758Z" fill="${lip}"/>
    <path d="M466 748 Q476 760 486 760M614 746 Q606 758 596 758" fill="none" stroke="${shade(lip, -0.3)}" stroke-width="6" stroke-linecap="round"/>`;
}

function beard(person) {
  if (!person.beard) return "";
  const full = person.beard === "full";
  const path =
    "M356 620 C366 700 390 752 432 808 C470 854 504 878 540 878 C576 878 610 854 648 808 C690 752 714 700 724 620 " +
    "C708 668 690 700 652 716 C620 728 596 718 570 718 C556 718 548 726 540 726 C532 726 524 718 510 718 C484 718 460 728 428 716 C390 700 372 668 356 620Z";
  return `
    <path d="${path}" fill="${person.hair}" opacity="${full ? 0.94 : 0.34}"/>
    <path d="M478 732 Q510 712 540 726 Q570 712 602 732 Q572 744 540 740 Q508 744 478 732Z" fill="${person.hair}" opacity="${full ? 0.94 : 0.4}"/>
    ${mouth({ ...person, smile: "closed" })}`;
}

function glasses(person) {
  if (!person.glasses) return "";
  return `<g fill="#cfe6ff" fill-opacity="0.12" stroke="${person.glasses}" stroke-width="9">
      <rect x="398" y="544" width="126" height="92" rx="40"/><rect x="556" y="544" width="126" height="92" rx="40"/>
    </g>
    <path d="M524 578 Q540 566 556 578M398 576 L352 566M682 576 L728 566" fill="none" stroke="${person.glasses}" stroke-width="9" stroke-linecap="round"/>`;
}

/** Hair behind the head, then hair over it. */
function hairstyle(person) {
  const c = person.hair;
  const lit = shade(c, 0.16);
  const strands = (d) => `<path d="${d}" fill="none" stroke="${lit}" stroke-width="7" stroke-linecap="round" opacity="0.55"/>`;
  switch (person.style) {
    case "waves":
      return {
        back: `<path d="M330 420 C280 560 320 640 282 760 C240 880 300 930 262 1040 C330 1120 430 1090 470 1010 L620 1010 C660 1100 770 1110 830 1040 C780 940 850 880 802 760 C764 660 800 560 748 420 C700 250 390 240 330 420Z" fill="${c}"/>
          ${strands("M322 640 C286 740 352 820 300 940M764 640 C806 740 744 830 796 950")}`,
        front: `<path d="M340 556 C322 362 408 244 546 248 C690 246 760 350 744 560 C726 470 690 414 640 382 C600 452 500 488 408 492 C378 512 354 532 340 556Z" fill="${c}"/>
          <path d="M338 520 C322 640 368 700 322 800 C296 720 300 620 338 520Z" fill="${c}"/>
          <path d="M744 520 C760 640 716 700 758 804 C788 720 784 620 744 520Z" fill="${c}"/>
          ${strands("M420 330 C480 292 560 290 610 322M390 420 C460 430 560 400 620 350M690 340 C730 390 742 440 744 500")}`,
      };
    case "long":
      return {
        back: `<path d="M326 440 C300 640 300 860 286 1040 C360 1086 440 1070 480 1010 H600 C640 1076 730 1086 796 1044 C780 860 784 640 754 440 C716 240 364 240 326 440Z" fill="${c}"/>
          ${strands("M330 620 C316 760 324 880 318 990M752 620 C766 760 758 880 764 990")}`,
        front: `<path d="M340 580 C318 370 404 248 540 250 C678 248 762 372 740 580 C724 466 672 380 552 330 C540 418 430 478 362 500 C350 524 344 552 340 580Z" fill="${c}"/>
          ${strands("M546 322 C500 390 430 440 374 462M566 320 C640 360 700 420 722 496")}`,
      };
    case "bob":
      return {
        back: `<path d="M318 470 C300 650 304 760 330 850 C400 880 450 850 470 800 H610 C630 850 690 880 752 850 C778 760 782 650 762 470 C726 240 354 240 318 470Z" fill="${c}"/>`,
        front: `<path d="M342 590 C320 380 396 258 540 258 C686 258 764 380 738 590 C728 520 716 462 690 420 C600 440 470 430 388 414 C364 460 350 520 342 590Z" fill="${c}"/>
          ${strands("M420 318 C500 286 600 290 668 340M410 396 C500 410 600 412 678 398")}`,
      };
    case "bun":
      return {
        back: `<circle cx="540" cy="232" r="112" fill="${c}"/>
          <path d="M338 470 C330 560 344 620 360 660 H720 C736 620 750 560 742 470 C716 250 364 250 338 470Z" fill="${c}"/>
          ${strands("M462 214 C494 160 590 156 622 214M478 262 C520 232 580 232 616 268")}`,
        front: `<path d="M346 566 C328 370 414 268 540 270 C668 268 754 370 734 566 C714 448 668 380 586 352 C540 402 440 422 390 436 C366 470 352 514 346 566Z" fill="${c}"/>
          ${strands("M420 330 C470 300 560 296 640 332M396 424 C460 410 530 390 566 360")}`,
      };
    case "curly": {
      const rand = random(person.seed);
      let curls = "";
      for (let i = 0; i < 130; i++) {
        const angle = Math.PI * (1.02 + rand() * 0.96);
        const reach = 0.72 + rand() * 0.34;
        const x = 540 + Math.cos(angle) * 214 * reach;
        const y = 484 + Math.sin(angle) * 232 * reach;
        if (y > 470 && x > 390 && x < 690) continue;
        curls += `<circle cx="${x}" cy="${y}" r="${30 + rand() * 22}" fill="${shade(c, (rand() - 0.45) * 0.24)}"/>`;
      }
      return { back: "", front: curls };
    }
    case "side":
      return {
        back: "",
        front: `<path d="M350 548 C326 430 346 330 420 276 C500 214 650 226 706 292 C744 338 750 430 730 548 C722 476 710 430 682 396 C600 420 500 396 450 344 C420 380 388 420 366 440 C356 470 352 508 350 548Z" fill="${c}"/>
          ${strands("M452 318 C520 272 620 268 690 318M470 348 C540 382 620 392 676 374M420 320 C400 344 380 380 372 420")}`,
      };
    case "crop":
    default:
      return {
        back: "",
        front: `<path d="M352 540 C330 364 420 268 540 268 C662 268 750 364 728 540 C716 458 700 410 668 384 C590 354 488 356 412 388 C380 414 364 462 352 540Z" fill="${c}"/>
          <path d="M352 540 C350 570 356 596 362 612 L378 470Z M728 540 C730 570 724 596 718 612 L702 470Z" fill="${c}" opacity="0.7"/>`,
      };
  }
}

function clothes(person) {
  const c = person.top;
  const dark = shade(c, -0.28);
  // Runs below the frame, so that a figure that stands further back is not cut off.
  const body = `M40 1760 C46 1300 130 1060 330 990 C390 972 440 948 456 920 H624 C640 948 690 972 750 990 C950 1060 1034 1300 1040 1760Z`;
  const neck = `M462 760 H618 V930 C618 978 590 1004 540 1004 C490 1004 462 978 462 930Z`;
  let detail = "";
  if (person.collar === "shirt") {
    detail = `<path d="M456 930 L540 1040 L486 1076 L418 956Z M624 930 L540 1040 L594 1076 L662 956Z" fill="${shade(c, 0.14)}"/>
      <path d="M540 1040 V1760" stroke="${dark}" stroke-width="8"/>
      ${[1120, 1210, 1300, 1390].map((y) => `<circle cx="540" cy="${y}" r="11" fill="${shade(c, 0.5)}"/>`).join("")}`;
  } else if (person.collar === "kurta") {
    detail = `<path d="M462 932 C480 1000 600 1000 618 932" fill="none" stroke="${shade(c, 0.45)}" stroke-width="14"/>
      <path d="M540 990 V1190" stroke="${shade(c, 0.45)}" stroke-width="10"/>
      ${[1030, 1090, 1150].map((y) => `<circle cx="540" cy="${y}" r="9" fill="${dark}"/>`).join("")}`;
  } else if (person.collar === "v") {
    detail = `<path d="M461 919 H619 L540 1072Z" fill="${person.skin}"/>
      <path d="M462 919 H618 C604 962 576 984 540 986 C504 984 476 962 462 919Z" fill="${shade(person.skin, -0.3)}" opacity="0.45"/>
      <path d="M458 926 L540 1076 L622 926" fill="none" stroke="${dark}" stroke-width="14" stroke-linejoin="round"/>`;
  } else {
    detail = `<path d="M458 934 C470 1030 610 1030 622 934" fill="none" stroke="${dark}" stroke-width="30"/>`;
  }
  return `
    <path d="${neck}" fill="${person.skin}"/>
    <path d="M462 800 C490 878 590 878 618 800 V860 C590 924 490 924 462 860Z" fill="${shade(person.skin, -0.3)}" opacity="0.55"/>
    <path d="${body}" fill="${c}"/>
    <path d="${body}" fill="url(#cloth)"/>
    <path d="M230 1440 C236 1220 262 1140 300 1090M850 1440 C844 1220 818 1140 780 1090" fill="none" stroke="${dark}" stroke-width="9" opacity="0.55" stroke-linecap="round"/>
    ${detail}`;
}

function figure(person) {
  const hair = hairstyle(person);
  const earrings = person.earrings
    ? `<circle cx="346" cy="668" r="17" fill="${person.earrings}"/><circle cx="734" cy="668" r="17" fill="${person.earrings}"/>`
    : "";
  return `${hair.back}${clothes(person)}${face(person)}${beard(person)}${hair.front}${earrings}${glasses(person)}`;
}

/** One member's photograph: a drawing of them in a place. */
export function portrait(person, shot = 0) {
  const scene = person.scenes[shot];
  const rand = random(person.seed * 100 + shot);
  const { place, top, bottom } = scene;
  // The first picture is close up, with room to be cropped to a tall screen.
  const [scale, x, y] = [[0.86, 76, 92], [0.74, 170, 300], [0.76, -40, 286]][shot];
  const table =
    place === "cafe" && shot > 0
      ? `<rect x="0" y="1150" width="${W}" height="200" fill="#3a2118"/><rect x="0" y="1150" width="${W}" height="14" fill="#a5694a"/>
         <ellipse cx="820" cy="1176" rx="120" ry="24" fill="#e9dccb"/>
         <path d="M752 1058 H888 C888 1140 864 1178 820 1178 C776 1178 752 1140 752 1058Z" fill="#f4e7d4"/>
         <path d="M888 1076 C946 1070 946 1140 874 1142" fill="none" stroke="#f4e7d4" stroke-width="18"/>
         <ellipse cx="820" cy="1058" rx="68" ry="16" fill="#8a4a2c"/>
         <path d="M796 1024 C774 988 826 962 800 920M850 1026 C830 992 880 968 856 930" fill="none" stroke="#fff" stroke-width="9" opacity="0.35" stroke-linecap="round"/>`
      : "";
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}">
    <defs>
      ${linear("bg", [[0, top], [1, bottom]])}
      ${linear("water", [[0, shade(bottom, -0.15)], [1, shade(bottom, -0.6)]])}
      ${radial("glow", [[0, "#ffe3b8", 0.85], [0.5, "#ffb070", 0.28], [1, "#ffb070", 0]])}
      ${radial("lamp", [[0, "#ffd48a", 0.8], [0.4, "#ff9a4a", 0.22], [1, "#ff7a3a", 0]])}
      ${linear("side", [[0, "#fff4e0", 0.16], [0.45, "#ffffff", 0], [1, "#3a120a", 0.24]], [0, 0, 1, 0])}
      ${linear("cloth", [[0, "#ffffff", 0.12], [0.5, "#ffffff", 0], [1, "#000000", 0.3]], [0, 0, 1, 0.4])}
      ${radial("blush", [[0, "#e4604a", 0.32], [1, "#e4604a", 0]])}
      ${radial("vignette", [[0.62, "#000000", 0], [1, "#000000", 0.42]])}
      ${blur("b14", 14)}${blur("b8", 6)}${grain}
    </defs>
    ${backgrounds[place](scene, rand)}
    <g transform="translate(${x} ${y}) scale(${scale})">${figure(person)}</g>
    ${table}
    <rect width="${W}" height="${H}" fill="url(#vignette)"/>
    <rect width="${W}" height="${H}" filter="url(#grain)" opacity="0.07"/>
  </svg>`;
}

/** Invented members. Any likeness to a person is chance. */
export const PEOPLE = {
  meera: {
    name: "Meera", gender: "woman", seed: 3, style: "waves", skin: "#c58a62", hair: "#24140f", iris: "#4a2b18",
    lip: "#b14f4a", lashes: true, smile: "open", eyes: "soft", top: "#e2a02f", collar: "v", earrings: "#f2cf7a",
    scenes: [
      { place: "wall", top: "#8a3d3a", bottom: "#3b1f2c" },
      { place: "sea", top: "#5b4a7a", bottom: "#d9805a" },
      { place: "cafe", top: "#6a3b2c", bottom: "#2a1712" },
    ],
  },
  arjun: {
    name: "Arjun", gender: "man", seed: 8, style: "side", skin: "#b87b52", hair: "#1c120e", iris: "#3a2214",
    lip: "#9a5348", beard: "full", glasses: "#2b2b33", smile: "closed", brows: "thick", top: "#2f4d74", collar: "shirt",
    scenes: [
      { place: "wall", top: "#3f6f73", bottom: "#17323a" },
      { place: "hills", top: "#9db9cf", bottom: "#e9c69a" },
      { place: "cafe", top: "#5c3327", bottom: "#25140f" },
    ],
  },
  nisha: {
    name: "Nisha", gender: "woman", seed: 12, style: "bun", skin: "#d29a70", hair: "#2a1712", iris: "#3d2413",
    lip: "#a84652", lashes: true, smile: "closed", top: "#2f7d62", collar: "kurta", earrings: "#e8e2d4",
    scenes: [
      { place: "park", top: "#a9c4a0", bottom: "#3c5c46" },
      { place: "wall", top: "#a85a3c", bottom: "#4a2320" },
      { place: "cafe", top: "#3f4a5c", bottom: "#181c26" },
    ],
  },
  kabir: {
    name: "Kabir", gender: "man", seed: 21, style: "curly", skin: "#a96d48", hair: "#17100d", iris: "#2e1b10",
    lip: "#8f4a42", beard: "stubble", smile: "open", top: "#b4462c", collar: "crew",
    scenes: [
      { place: "wall", top: "#c7a067", bottom: "#6b4630" },
      { place: "park", top: "#bfd0a6", bottom: "#44603a" },
      { place: "sea", top: "#3f567a", bottom: "#c98560" },
    ],
  },
  tara: {
    name: "Tara", gender: "woman", seed: 31, style: "bob", skin: "#e0ad86", hair: "#3a2117", iris: "#4d3020",
    lip: "#c25a55", lashes: true, smile: "open", top: "#3c6d8c", collar: "crew",
    scenes: [
      { place: "cafe", top: "#74462f", bottom: "#2b1811" },
      { place: "park", top: "#c4d4b0", bottom: "#4a6644" },
      { place: "wall", top: "#6b4a74", bottom: "#2b1d38" },
    ],
  },
  dev: {
    name: "Dev", gender: "man", seed: 44, style: "crop", skin: "#c99168", hair: "#20130e", iris: "#3b2415",
    lip: "#9c5549", smile: "closed", brows: "flat", top: "#4d5b3a", collar: "crew",
    scenes: [
      { place: "park", top: "#d8c79a", bottom: "#5a6a3e" },
      { place: "hills", top: "#a7bdd6", bottom: "#d9b38c" },
      { place: "wall", top: "#40506e", bottom: "#1c2438" },
    ],
  },
};

/** A cafe's picture, 1600 by 1200: an invented room, nobody in it. */
export function cafe() {
  const rand = random(77);
  const table = (x, y, s) => `<g transform="translate(${x} ${y}) scale(${s})">
    <ellipse cx="0" cy="0" rx="170" ry="34" fill="#8a5238"/><ellipse cx="0" cy="-6" rx="170" ry="32" fill="#a66a48"/>
    <path d="M-12 16 H12 V220 H-12Z M-80 214 H80 V232 H-80Z" fill="#2b1812"/>
    <path d="M-86 -62 H-26 C-26 -20 -38 -8 -56 -8 C-74 -8 -86 -20 -86 -62Z" fill="#f4e7d4"/>
    <path d="M36 -56 H92 C92 -18 82 -8 64 -8 C46 -8 36 -18 36 -56Z" fill="#e25b38"/>
    <path d="M-62 -84 C-76 -108 -44 -122 -60 -146" fill="none" stroke="#fff" stroke-width="7" opacity="0.4" stroke-linecap="round"/></g>`;
  const chair = (x, y, flip) => `<g transform="translate(${x} ${y}) scale(${flip} 1)" stroke="#20110d" stroke-width="18" fill="none" stroke-linecap="round">
    <path d="M-60 -190 C-40 -250 50 -250 70 -190 M-60 -190 V190 M70 -190 V0 M-70 0 H90 M80 0 V190"/></g>`;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="1200" viewBox="0 0 1600 1200">
    <defs>
      ${linear("room", [[0, "#7a3f31"], [1, "#2a1512"]])}
      ${linear("dusk", [[0, "#3b2a55"], [0.6, "#c8613f"], [1, "#f5b06a"]])}
      ${radial("lamp", [[0, "#ffe1a8", 0.95], [0.3, "#ffb35c", 0.35], [1, "#ff7a3a", 0]])}
      ${blur("b6", 6)}${grain}
    </defs>
    <rect width="1600" height="1200" fill="url(#room)"/>
    ${[130, 620, 1110]
      .map((x) => `<path d="M${x} 760 V330 C${x} 120 ${x + 360} 120 ${x + 360} 330 V760Z" fill="url(#dusk)"/>
        <path d="M${x + 180} 172 V760 M${x} 470 H${x + 360}" stroke="#2a1512" stroke-width="16"/>
        <path d="M${x} 760 V330 C${x} 120 ${x + 360} 120 ${x + 360} 330 V760Z" fill="none" stroke="#b9744f" stroke-width="22"/>`)
      .join("")}
    <rect y="820" width="1600" height="380" fill="#3a1f17"/>
    ${Array.from({ length: 9 }, (_, i) => `<path d="M${i * 220 - 200} 1200 L${i * 190} 820" stroke="#2a150f" stroke-width="6"/>`).join("")}
    ${[310, 800, 1290]
      .map((x, i) => `<path d="M${x} 0 V${170 + (i % 2) * 70}" stroke="#1d0e0b" stroke-width="6"/>
        <circle cx="${x}" cy="${230 + (i % 2) * 70}" r="240" fill="url(#lamp)"/>
        <path d="M${x - 62} ${230 + (i % 2) * 70} C${x - 62} ${150 + (i % 2) * 70} ${x + 62} ${150 + (i % 2) * 70} ${x + 62} ${230 + (i % 2) * 70}Z" fill="#e25b38"/>
        <circle cx="${x}" cy="${240 + (i % 2) * 70}" r="20" fill="#fff0cc"/>`)
      .join("")}
    ${[40, 1500]
      .map((x) => `<path d="M${x - 70} 1010 H${x + 70} L${x + 46} 1150 H${x - 46}Z" fill="#c9a06a"/>
        ${Array.from({ length: 26 }, () => {
          const lx = x + (rand() - 0.5) * 220;
          const ly = 800 + rand() * 220;
          return `<ellipse cx="${lx}" cy="${ly}" rx="${30 + rand() * 30}" ry="17" fill="${shade("#4f7a4a", (rand() - 0.5) * 0.4)}" transform="rotate(${rand() * 180} ${lx} ${ly})"/>`;
        }).join("")}`)
      .join("")}
    ${chair(230, 900, 1)}${chair(640, 900, -1)}${table(435, 900, 1.05)}
    ${chair(1010, 960, 1)}${chair(1430, 960, -1)}${table(1220, 960, 1.15)}
    <rect width="1600" height="1200" filter="url(#grain)" opacity="0.08"/>
  </svg>`;
}

/** An event's cover, 1600 by 900: a path round a lake in the morning. */
export function lakePath() {
  const rand = random(91);
  const runner = (x, y, s, colour) => `<g transform="translate(${x} ${y}) scale(${s})" stroke-linecap="round" fill="none">
    <circle cx="8" cy="-92" r="17" fill="#2b1a16"/>
    <path d="M2 -68 L-10 -12" stroke="${colour}" stroke-width="30"/>
    <path d="M-10 -12 L22 20 L16 66 M-10 -12 L-30 32 L-66 44" stroke="#241714" stroke-width="15"/>
    <path d="M0 -58 L30 -34 L52 -52 M0 -58 L-34 -40 L-40 -12" stroke="#8a5a40" stroke-width="12"/></g>`;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="900" viewBox="0 0 1600 900">
    <defs>
      ${linear("sky", [[0, "#8fb4d2"], [0.7, "#f6c99a"], [1, "#f8e0b8"]])}
      ${linear("lake", [[0, "#b9b7b4"], [1, "#4d7385"]])}
      ${radial("sun", [[0, "#fff0c2", 1], [0.3, "#ffcf87", 0.55], [1, "#ffcf87", 0]])}
      ${grain}
    </defs>
    <rect width="1600" height="900" fill="url(#sky)"/>
    <circle cx="1180" cy="330" r="330" fill="url(#sun)"/><circle cx="1180" cy="340" r="66" fill="#fff0c8"/>
    <path d="M0 430 C180 330 330 420 480 390 C700 300 900 420 1100 410 C1300 380 1460 340 1600 400 V520 H0Z" fill="#6f8b72"/>
    <rect y="490" width="1600" height="190" fill="url(#lake)"/>
    ${Array.from({ length: 60 }, () => `<rect x="${980 + rand() * 420}" y="${505 + rand() * 150}" width="${16 + rand() * 80}" height="4" rx="2" fill="#ffe8bd" opacity="${0.2 + rand() * 0.5}"/>`).join("")}
    <path d="M0 640 C400 590 800 700 1600 620 V900 H0Z" fill="#4f7446"/>
    <path d="M0 770 C420 690 960 800 1600 724 V832 C960 900 420 820 0 890Z" fill="#d9b58c"/>
    ${Array.from({ length: 150 }, () => {
      const x = rand() < 0.5 ? rand() * 330 : 1290 + rand() * 330;
      const y = 80 + rand() * 420;
      return `<ellipse cx="${x}" cy="${y}" rx="${30 + rand() * 46}" ry="${22 + rand() * 24}" fill="${shade("#3f6440", (rand() - 0.5) * 0.4)}"/>`;
    }).join("")}
    <path d="M150 340 V690 M1470 330 V680" stroke="#4a3022" stroke-width="30"/>
    ${runner(520, 735, 1.15, "#e2553a")}${runner(720, 752, 1.0, "#2f4d74")}${runner(900, 741, 1.08, "#e2a02f")}
    <rect width="1600" height="900" filter="url(#grain)" opacity="0.07"/>
  </svg>`;
}

/** Draws an SVG in the browser page and returns it as a JPEG. */
export async function jpeg(page, svg, quality = 0.9) {
  const data = await page.evaluate(
    async ({ svg, quality }) => {
      const url = URL.createObjectURL(new Blob([svg], { type: "image/svg+xml" }));
      const image = new Image();
      image.src = url;
      await image.decode();
      const canvas = document.createElement("canvas");
      canvas.width = image.width;
      canvas.height = image.height;
      canvas.getContext("2d").drawImage(image, 0, 0);
      URL.revokeObjectURL(url);
      return canvas.toDataURL("image/jpeg", quality).split(",")[1];
    },
    { svg, quality },
  );
  return Buffer.from(data, "base64");
}
