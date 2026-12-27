MEDICINE BUDDY WEBSITE PACKAGE

Upload this site to InfinityFree
1. Extract Medicine-Buddy-website.zip on your computer.
2. Open the website's htdocs folder in the InfinityFree file manager or FTP client.
3. Upload index.html, styles.css, script.js, README-UPLOAD.txt, ASSET-CREDITS.txt, and the assets folder directly into htdocs.
4. Confirm index.html is directly inside htdocs, then open your domain.

The zip has the site files at its top level, so it can also be extracted into htdocs.
The page uses relative asset links and does not depend on a particular domain name.

The linked GitHub release contains these files
- Medicine-Buddy-v0.1.10.apk
- Medicine-Buddy-v0.1.10.apk.sha256

The site's download buttons link directly to the v0.1.10 APK on GitHub Releases.
When publishing a newer version, update those button links in index.html. The
APK is about 108 MiB, so it is served from GitHub Releases rather than this
website host.

Downloads
The Android APK is intentionally not included in this website package. InfinityFree's hosting rules prohibit APK files and its per-file limit is 10 MB. Keep the APK attached to GitHub Releases. The website's download buttons link directly to the v0.1.10 APK there.

Motion and accessibility
The site uses subtle scroll reveals and card hover effects, with no loading screen. Visitors who prefer reduced motion see static content and effects are minimized.

Contact form
The form opens the visitor's email app with the message filled in. The visitor reviews and sends the email themselves. This keeps the static site self-contained and avoids relying on InfinityFree's restricted PHP mail service.

Privacy
The contact page asks visitors not to include prescriptions or personal health details. The form does not submit data to this website.
