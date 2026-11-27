import { release } from "./config";
import { Icon, Mark } from "../components/icons";
import { PlayerProvider } from "../components/player";
import {
  FeaturedTrack,
  ProductTour,
  StudioGallery,
} from "../components/scenes";

function Download() {
  if (!release.download) {
    return (
      <a href={release.github || "#download"} className="download-main">
        <Icon name="apple" size={19} />
        Build Pulse from source
      </a>
    );
  }
  return (
    <a href={release.download} download className="download-main">
      <Icon name="apple" size={19} />
      Download for macOS
    </a>
  );
}
function GitHub() {
  return release.github ? <a href={release.github}>GitHub</a> : null;
}
export default function Page() {
  return (
    <PlayerProvider>
      <a className="skip" href="#features">
        Skip to product demo
      </a>
      <header className="wrap nav" id="top">
        <a href="#top" aria-label="Pulse home">
          <Mark />
        </a>
        <nav aria-label="Main navigation">
          <a href="#features">Features</a>
          <GitHub />
          <a
            className="nav-download"
            href={release.download || "#download"}
            download={release.download ? true : undefined}
          >
            {release.download ? "Download" : "Build"}
            {release.download && <Icon name="download" size={15} />}
          </a>
        </nav>
      </header>
      <main>
        <section className="masthead wrap" aria-labelledby="hero-title">
          <div className="mast-title">
            <p>Audio-reactive desktop for macOS</p>
            <h1 id="hero-title">
              <span>Don’t just listen.</span>{" "}
              <span>
                Feel it<span className="full-stop">.</span>
              </span>
            </h1>
          </div>
          <div className="mast-strip">
            <div className="mast-action">
              <Download />
              <small>Free for macOS</small>
            </div>
            <div className="mast-sound">
              <FeaturedTrack />
            </div>
          </div>
        </section>
        <ProductTour />
        <StudioGallery />
        <section className="release wrap" id="download">
          <div className="release-intro">
            <p>Music deserves more than sound.</p>
            <span>Free for macOS.</span>
          </div>
          <div className="release-poster">
            <h2>Pulse.</h2>
            <img
              src="/media/pulse-logo.png"
              width={204}
              height={204}
              alt=""
              loading="lazy"
            />
          </div>
          <div className="release-details">
            <div>
              {release.download || release.github ? <Download /> : (
                <p>
                  On an Apple silicon Mac, run <code>bash Scripts/package.sh</code>{" "}
                  from the Pulse repository to create the installer.
                </p>
              )}
              <p>
                Version {release.version} · {release.requirements}
              </p>
            </div>
            <details className="install">
              <summary>
                Installation instructions <Icon name="chevron" size={16} />
              </summary>
              <ol>
                <li>
                  Open <strong>pulse.dmg</strong>, drag <strong>PULSE</strong>{" "}
                  to Applications, then open it from Applications.
                </li>
                <li>
                  Choose <strong>Enable System Audio</strong> and grant access
                  for desktop effects.
                </li>
                <li>
                  Connect Spotify or Music from the Pulse menu. Allow Automation
                  for lyrics and playback controls.
                </li>
              </ol>
            </details>
          </div>
          <aside className="launch-help" aria-labelledby="launch-help-title">
            <h3 id="launch-help-title">If macOS says “PULSE” Not Opened</h3>
            <ol>
              <li>
                Click <strong>Done</strong> in the alert.
              </li>
              <li>
                Go to <strong>System Settings → Privacy &amp; Security</strong>,
                scroll down to <strong>Security</strong>, and select{" "}
                <strong>Open Anyway</strong> for Pulse.
              </li>
              <li>
                Confirm <strong>Open</strong> or <strong>Open Anyway</strong>{" "}
                and authenticate if prompted.
              </li>
            </ol>
            <p>
              If the button is missing, try opening Pulse again from
              Applications, then return to Privacy &amp; Security. The button is
              available for about an hour after a blocked launch.
            </p>
            <a href="https://support.apple.com/en-us/102445">
              Apple’s guide to opening apps safely
            </a>
          </aside>
        </section>
      </main>
      <footer className="wrap footer">
        <a href="#top" aria-label="Pulse home">
          <Mark />
        </a>
        <GitHub />
        <a href="#top">Back to top</a>
      </footer>
    </PlayerProvider>
  );
}
