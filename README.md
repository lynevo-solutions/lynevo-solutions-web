# lynevo.fi

The public website. A push to `main` deploys it to www.lynevo.fi (Vercel, Git
integration); a push to any other branch gives a preview URL.

## Editing

Edit `index.html` and `tietosuoja.html` directly. They are the source and stay
readable; Vercel runs `npm run build`, which writes the served copy to `dist/`:

- every file under `media/` and `fonts/` gets a content hash in its name
  (`hero-2-land.av1.mp4` becomes `hero-2-land.av1.3f9a2c1b0e.mp4`) and every
  reference to it is rewritten, so those files are cached for a year and a
  changed file is always a new URL. Refer to them as `/media/...` and
  `/fonts/...`;
- inline CSS, JS and JSON-LD are minified;
- the build fails if a page refers to a `/media/` or `/fonts/` file that does not exist.

To check a change locally: `npm ci && npm run build`, then serve `dist/`.

## Hero videos

Four clips in `media/hero-N-{land,wide,port}.{av1,hevc,h264}.mp4`, made by
`tools/encode-hero-videos.sh` (sources, framings, quality target and the CRF
per file are in it). The page picks the framing for the screen and the smallest
codec the device decodes in hardware; the file list is in the hero `<script>` in
`index.html`. `media/hero-1-poster-*` is the first frame of clip 1, shown until
the video starts and instead of it under reduced motion or Save-Data; the script
makes it too. Replacing a clip means re-running the script for it
(`ONLY="3-land-av1 ..."` limits the run) and checking the VMAF it prints.
