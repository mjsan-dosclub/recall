export const appStoreUrl = 'https://apps.apple.com/in/app/recall-voice-follow-ups/id6833462172';
export const googlePlayUrl = 'https://play.google.com/store/apps/details?id=com.touchmarkdes.recall';

export default function StoreDownloads() {
  return (
    <div className="site-download" aria-label="Download Recall">
      <img src="/recall-icon-v2-192.png" width="48" height="48" alt="Recall app icon" />
      <div>
        <p>Download Recall</p>
        <div className="site-store-links">
          <a href={appStoreUrl}><small>iPhone and iPad</small>App Store</a>
          <a href={googlePlayUrl}><small>Android</small>Google Play</a>
        </div>
      </div>
    </div>
  );
}
