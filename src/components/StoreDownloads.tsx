export const appStoreUrl = 'https://apps.apple.com/in/app/recall-voice-follow-ups/id6833462172';
export const googlePlayUrl = 'https://play.google.com/store/apps/details?id=com.touchmarkdes.recall';

export default function StoreDownloads() {
  return (
    <section className="site-download" aria-label="Download Recall">
      <p>Download Recall</p>
      <div className="site-store-links">
        <a href={appStoreUrl}>
          <img
            className="site-app-store-badge"
            src="/app-store-badge.svg"
            width="120"
            height="40"
            alt="Download on the App Store for iPhone and iPad"
          />
        </a>
        <a href={googlePlayUrl}>
          <img
            className="site-google-play-badge"
            src="/google-play-badge.png"
            width="646"
            height="250"
            alt="Get it on Google Play for Android"
          />
        </a>
      </div>
    </section>
  );
}
