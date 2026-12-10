# Subject banner art

`UI/BannerArtData.swift` is generated from the website's banners (`ppSubjBanner` in
`packcore/static/studio.js`), so the iPhone draws exactly the same pictures.

    node extract.js ../../../markyield/packcore/static/studio.js > /tmp/art.json
    python3 convert.py /tmp/art.json ../../PaperPilot/UI/BannerArtData.swift

Colours and motion timings live in `UI/BannerArt.swift` and mirror `studio.css`
("Subject banners (Questions directory)").
