import { release } from "./config";
import { Icon } from "../components/icons";
import { Coffee } from "../components/coffee";
import { PlayerProvider } from "../components/player";
import { ProductTour, StudioGallery } from "../components/scenes";
import "./workspace.css";

const features = [
  { number: "01", name: "Music, at a glance.", copy: "See what’s playing in Spotify or Apple Music. Pause, skip, or go back without leaving the window you’re in.", details: ["Playback controls", "Live Lyrics", "Edge Glow"] },
  { number: "02", name: "Tools for the quiet moments.", copy: "When nothing’s playing, the Island becomes a launcher. Check your calendar, start a countdown, or read a script without opening another window.", details: ["Calendar", "Timer & Stopwatch", "Teleprompter"] },
  { number: "03", name: "Drop a file. Get it done.", copy: "Drag a file to the notch and pick an action. Exports stay on your Mac and save as new files, so the original stays put.", details: ["Crop & resize images", "Merge & split PDFs", "Trim & convert video"] },
];

function Brand({ bare = false }: { bare?: boolean }) {
  return (
    <a href="#top" className="pulse-brand" aria-label="PULSE home">
      {bare ? (
        <svg aria-hidden="true" width="25" height="24" viewBox="0 0 40 38" fill="none">
          <path d="M4 15v8m8-12v16m8-21v26m8-22.5v19m8-14v10"
                stroke="currentColor" strokeWidth="3.5" strokeLinecap="round" />
        </svg>
      ) : <img src="/media/pulse-mark.svg" width={31} height={31} alt="" />}
      <span>PULSE</span>
    </a>
  );
}

function Download() {
  return (
    <a href={release.download || release.github || "#download"} download={release.download ? true : undefined} className="pulse-cta">
      <Icon name={release.download ? "apple" : "download"} size={18}/>
      {release.download ? "Download for Mac" : release.github ? "Build from source" : "Get the build instructions"}
    </a>
  );
}

export default function Page() {
  return (
    <PlayerProvider>
      <div className="pulse-site" id="top">
        <a className="skip" href="#island">Skip to the Island preview</a>
        <header className="pulse-shell pulse-nav">
          <Brand bare />
          <nav aria-label="Main navigation">
            <a href="#features">Try the Island</a>
            <a href="#studio">Studio</a>
            <a className="pulse-nav-cta" href="#download">Get PULSE <Icon name="download" size={15}/></a>
          </nav>
        </header>
        <main>
          <section className="pulse-shell pulse-hero" id="island" aria-labelledby="hero-title">
            <div className="pulse-hero-copy">
              <h1 id="hero-title">Make more of <em>the notch.</em></h1>
            </div>
            <div className="pulse-hero-aside">
              <p className="pulse-lede">Control your music, check what’s next, or edit a file. All from the notch, without leaving the app you’re in.</p>
              <div className="pulse-hero-actions"><Download /><a href="#features">Try the demo <span aria-hidden="true">↓</span></a></div>
              <small>Free · {release.requirements}</small>
            </div>
          </section>
          <div className="pulse-audio">
            <ProductTour />
          </div>
          <section className="pulse-paper" id="what-it-does" aria-labelledby="feature-title">
            <div className="pulse-shell pulse-features">
              <div className="pulse-section-heading">
                <p className="pulse-kicker">Three ways to use PULSE</p>
                <h2 id="feature-title">A little space.<br/>A lot you can do.</h2>
              </div>
              <div className="pulse-feature-list">
                {features.map((feature) => (
                  <article className="pulse-feature" key={feature.number}>
                    <span className="pulse-feature-index" aria-hidden="true">{feature.number}</span>
                    <div>
                      <h3>{feature.name}</h3><p>{feature.copy}</p>
                      <ul aria-label="Included features">{feature.details.map((detail) => <li key={detail}>{detail}</li>)}</ul>
                    </div>
                  </article>
                ))}
              </div>
            </div>
          </section>
          <StudioGallery />
          <section className="pulse-shell pulse-release" id="download" aria-labelledby="download-title">
            <div>
              <p className="pulse-kicker">Free for Mac</p>
              <h2 id="download-title">Give the notch<br/>a job.</h2>
              <p>{release.requirements}</p>
              <div className="pulse-release-actions">
                {release.download || release.github ? <Download /> : <p>Run <code>bash Scripts/package.sh</code> from the PULSE repository to build your installer.</p>}
                {release.supportUpiId && <Coffee upiId={release.supportUpiId} />}
              </div>
            </div>
            <div className="pulse-release-notes">
              <details open>
                <summary>Install PULSE</summary>
                <ol>
                  <li>Open <strong>pulse.dmg</strong>, drag PULSE into Applications, then open it.</li>
                  <li>Enable System Audio if you want audio effects. Quick Tools and File Actions don’t need it.</li>
                  <li>Allow Calendar access only if you want to see your events. Video and audio exports require FFmpeg.</li>
                </ol>
              </details>
              <aside className="pulse-launch-help" aria-labelledby="launch-help-title">
                <h3 id="launch-help-title">If macOS says “PULSE” Not Opened</h3>
                <p>Use these steps only for a PULSE build you downloaded from a source you trust.</p>
                <ol>
                  <li>Click <strong>Done</strong> in the alert.</li>
                  <li>Open <strong>System Settings → Privacy &amp; Security</strong>, scroll to <strong>Security</strong>, and choose <strong>Open Anyway</strong> for PULSE.</li>
                  <li>Confirm <strong>Open</strong> or <strong>Open Anyway</strong> and authenticate if prompted.</li>
                </ol>
                <p>If <strong>Open Anyway</strong> is missing, try opening PULSE again from Applications, then return to Privacy &amp; Security. The button is available for about an hour after a blocked launch.</p>
                <p>If macOS says the app is damaged or will harm your Mac, don’t override the warning.</p>
                <a className="pulse-inline-link" href="https://support.apple.com/en-us/102445">Apple’s guide to opening apps safely</a>
              </aside>
            </div>
          </section>
        </main>
        <footer className="pulse-shell pulse-footer">
          <Brand bare />
          <p>Music, files, and everyday tools for macOS.</p>
          {release.github ? <a href={release.github}>GitHub ↗</a> : <a href="#top">Back to top ↑</a>}
        </footer>
      </div>
    </PlayerProvider>
  );
}
