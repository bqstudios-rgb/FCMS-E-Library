import { useState } from 'react';
import Turnstile from './Turnstile';

export default function PasteNotes({ courses, onDone }) {
  const [f, setF] = useState({ name: '', title: '', course: '', text: '' });
  const [tok, setTok] = useState('');
  const [wkey, setWkey] = useState(0);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value });

  const submit = async (e) => {
    e.preventDefault();
    setErr('');
    if (!tok) return setErr('Please complete the verification.');
    setBusy(true);
    try {
      const r = await fetch('/api/public/paste', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ ...f, turnstile: tok }),
      });
      const d = await r.json().catch(() => ({}));
      if (!r.ok || !d.ticket) throw new Error(d.error || 'Submission failed. Please try again.');
      onDone(d);
    } catch (x) {
      setErr(x.message);
      setTok('');
      setWkey(wkey + 1);
    }
    setBusy(false);
  };

  return (
    <form onSubmit={submit}>
      <label>Your name
        <input value={f.name} onChange={set('name')} minLength={2} maxLength={60} required />
      </label>
      <label>Title
        <input value={f.title} onChange={set('title')} minLength={3} maxLength={120} required />
      </label>
      <label>Course
        <select value={f.course} onChange={set('course')} required>
          <option value="">Choose a course</option>
          {courses.map((c) => (
            <option key={c.id} value={c.id}>{c.code} {c.title}</option>
          ))}
        </select>
      </label>
      <label>Notes (plain text, 50,000 characters maximum)
        <textarea value={f.text} onChange={set('text')} rows={12} minLength={20} maxLength={50000} required />
      </label>
      <Turnstile key={wkey} action="contribute" onToken={setTok} />
      {err && <div className="notice">{err}</div>}
      <button type="submit" className="btn-primary" disabled={busy}>
        {busy ? 'Submitting...' : 'Submit for review'}
      </button>
    </form>
  );
}
