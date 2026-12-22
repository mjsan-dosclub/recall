import type { Metadata } from 'next';
import Link from 'next/link';
import StoreDownloads from '@/components/StoreDownloads';

export const metadata: Metadata = {
  title: 'How to use Recall',
  description: 'Practice creating follow-ups, meetings and reminders with Recall. Learn how to review a voice note and what to expect on each device.',
};

const examples = [
  {
    title: 'Follow-up',
    phrase: 'Follow up with Richard tomorrow about the proposal.',
    timing: 'Tomorrow · Any time',
    detail: 'A task for tomorrow with no individual alert. Add a time only if you want a timed reminder.',
  },
  {
    title: 'Meeting',
    phrase: 'I have a meeting with Arvind tomorrow at 3 p.m.',
    timing: 'Tomorrow · 3:00 PM IST',
    detail: 'A meeting at the time you said. Check the name, date and time in Review details before saving.',
  },
  {
    title: 'Reminder',
    phrase: 'Remind me tomorrow at 11 a.m. to send the presentation.',
    timing: 'Tomorrow · 11:00 AM IST',
    detail: 'A timed reminder. Enable notifications on the device where you want the alert.',
  },
];

export default function HowToUse() {
  return (
    <div className="recall-site">
      <header className="site-nav">
        <Link className="site-brand" href="/" aria-label="Recall home">
          <img src="/recall-icon-v2-192.png" width="42" height="42" alt="" />
          Recall
        </Link>
        <Link className="site-button site-button-small" href="/app">Open Recall</Link>
      </header>
      <main className="recall-guide">
        <section className="site-section guide-intro">
          <h1>How to use Recall</h1>
          <p className="site-lead">Say a follow-up, meeting or reminder out loud. Check what Recall heard, then save it.</p>
          <nav className="guide-links" aria-label="Guide sections">
            <a href="#getting-started">Getting started</a>
            <a href="#practice">Practice phrases</a>
            <a href="#devices">Using your devices</a>
            <a href="#assistants">Siri and Google</a>
          </nav>
        </section>
        <section className="site-section" id="getting-started" aria-labelledby="getting-started-title">
          <h2 id="getting-started-title">From spoken note to saved action</h2>
          <ol className="site-grid guide-steps">
            <li className="site-feature"><h3>Speak or type</h3><p>Open Recall and tap the microphone. Say what needs doing. A person’s name is optional, and you can also type the note.</p></li>
            <li className="site-feature"><h3>Review the details</h3><p>Stop recording and choose <strong>Review details</strong>. Check the action, name, date and time. Edit anything Recall misheard.</p></li>
            <li className="site-feature"><h3>Save and find it</h3><p>Tap <strong>Save</strong> and check your action list. Enable notifications for timed reminders.</p></li>
          </ol>
        </section>
        <section className="site-section" id="practice" aria-labelledby="practice-title">
          <h2 id="practice-title">Try saying these in Recall</h2>
          <div className="site-grid">
            {examples.map(({ title, phrase, timing, detail }) => (
              <article className="site-feature guide-example" key={title}>
                <h3>{title}</h3>
                <blockquote>“{phrase}”</blockquote>
                <p className="guide-timing">{timing}</p>
                <p>{detail}</p>
              </article>
            ))}
          </div>
          <aside className="guide-note">
            <h3>What if I skip the date and time?</h3>
            <p>Try “Follow up with Richard.” On the website it stays on your list as an unscheduled task. In iPhone and Watch TestFlight build 19, it appears as <strong>Today · Any time</strong>. Both save without an individual alert. If your Android or iPhone build asks for a time, use the website to save an untimed follow-up.</p>
          </aside>
        </section>
        <section className="site-section" id="devices" aria-labelledby="devices-title">
          <h2 id="devices-title">Using Recall on your devices</h2>
          <StoreDownloads />
          <div className="site-grid">
            <article className="site-feature"><h3>Website</h3><p>Sign in, tap the microphone and allow browser access when prompted. You can type your note if speech recognition is unavailable. For timed alerts, enable notifications in Recall and in your browser.</p></article>
            <article className="site-feature"><h3>iPhone and Android</h3><p>Open Recall and tap <strong>Speak</strong> to record. Review the result before saving. Allow microphone access for recording and notifications for timed reminders.</p></article>
            <article className="site-feature"><h3>Apple Watch beta</h3><p>Open Recall on your paired iPhone and sign in. On the Watch, tap <strong>Sync with iPhone</strong>. To dictate, open <strong>New note</strong> and tap <strong>Send to iPhone</strong>, then review and save the draft on your phone. Completing or snoozing an existing action syncs without a review step.</p></article>
          </div>
        </section>
        <section className="site-section" id="assistants" aria-labelledby="assistants-title">
          <div className="guide-note guide-assistants">
            <h2 id="assistants-title">Siri and Google voice commands</h2>
            <p><strong>Planned for a future update.</strong> These examples show the voice flow we’re aiming for. On build 19, start inside Recall with <strong>Speak</strong> on iPhone or <strong>New note</strong> on Apple Watch. On Android, use <strong>Speak</strong> inside Recall.</p>
            <div className="guide-assistant-grid">
              <article className="site-feature guide-example">
                <h3>Siri on iPhone and Apple Watch</h3>
                <blockquote>“Hey Siri, schedule a meeting in Recall.”</blockquote>
                <p>When asked for the details, say “Proposal review with Arvind, tomorrow at 3 p.m.” Then confirm the title and time before saving.</p>
              </article>
              <article className="site-feature guide-example">
                <h3>Google voice on Android</h3>
                <blockquote>“Hey Google, create a reminder in Recall.”</blockquote>
                <p>When asked for the details, say “Send the presentation tomorrow at 11 a.m.” Then confirm the time before saving.</p>
              </article>
            </div>
            <p>Once assistant support is available, an untimed request such as “Add a follow-up with Richard in Recall” is intended to land under <strong>Today · Any time</strong>. Until then, your device may route scheduling requests to its calendar or reminders app.</p>
          </div>
        </section>
      </main>
      <footer className="site-footer">
        <Link className="site-brand" href="/">Recall</Link>
        <nav aria-label="Footer"><Link href="/app">Open Recall</Link><Link href="/support">Support</Link></nav>
      </footer>
    </div>
  );
}
