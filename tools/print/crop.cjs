// Pillow supplies a small, already oriented RGBA analysis image on stdin.
const fs = require("node:fs");
const smartcrop = require("smartcrop");
const [width, height, across, down] = process.argv.slice(2, 6).map(Number);
const boxes = JSON.parse(process.argv[6]);
const pixels = new smartcrop.ImgData(width, height, new Uint8ClampedArray(fs.readFileSync(0)));
const boost = boxes.map(([l, t, r, b]) => ({
  x: Math.floor(l * width), y: Math.floor(t * height),
  width: Math.ceil((r - l) * width), height: Math.ceil((b - t) * height), weight: 1
}));
smartcrop.crop(pixels, {
  width: across, height: down, boost, prescale: false, minScale: 1, step: 2,
  imageOperations: {open: async image => image, getData: async image => image}
}).then(({topCrop}) => process.stdout.write(JSON.stringify(topCrop)));
