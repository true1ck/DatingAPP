"use client";

// Check-in on a phone: point the camera at the ticket, type the code, or find
// the name. One panel answers all three, so that what it says is always about
// the person just checked. The forms post without scripts; the camera needs them.

import jsQR from "jsqr";
import { unstable_rethrow } from "next/navigation";
import {
  useActionState,
  useCallback,
  useEffect,
  useRef,
  useState,
  useTransition,
  type FormEvent,
} from "react";
import {
  checkIn,
  checkInGuest,
  type DoorState,
} from "@/app/(partner)/partner/events/[id]/door/actions";
import { button, input } from "@/components/button";
import { DoorGuests } from "@/components/door-guests";
import { Empty } from "@/components/notice";
import { freshScan, refused, ticketCode, type DoorResult } from "@/lib/partner/door";
import type { Guest } from "@/lib/rpc/partners";

const panels = {
  in: "bg-ink text-paper",
  already: "border border-ink bg-soft text-ink",
  refused: "bg-danger text-on-danger",
};

/** What the door says about the last ticket or name. */
function ResultPanel({ result }: { result: DoorResult }) {
  return (
    <div data-result={result.kind} className={`rounded-card px-4 py-6 text-center ${panels[result.kind]}`}>
      <p className="font-serif text-[36px] leading-tight break-words">{result.title}</p>
      <p className="mt-1 text-sm break-words">{result.detail}</p>
    </div>
  );
}

const cameraProblems = {
  insecure: "This browser only opens the camera on a secure (https) page. Type the code instead.",
  denied:
    "The camera is blocked. Allow it for this site in your browser's settings, or type the code instead.",
  unavailable: "The camera didn't open. Close other apps that use it and try again, or type the code.",
};

type Camera = keyof typeof cameraProblems;

const stop = (stream: MediaStream) => stream.getTracks().forEach((track) => track.stop());

/** Reads QR codes from the back camera while it is on. */
function Scanner({ onCode }: { onCode: (code: string) => void }) {
  const video = useRef<HTMLVideoElement>(null);
  const latest = useRef(onCode);
  const shown = useRef(true);
  const [stream, setStream] = useState<MediaStream | null>(null);
  const [problem, setProblem] = useState<Camera | null>(null);
  const [opening, setOpening] = useState(false);

  useEffect(() => {
    latest.current = onCode;
  }, [onCode]);

  useEffect(() => {
    shown.current = true;
    return () => {
      shown.current = false;
    };
  }, []);

  useEffect(() => {
    const element = video.current;
    if (!stream || !element) return;
    element.srcObject = stream;
    element.play().catch(() => {});
    // Another app can take the camera away.
    const lost = () => {
      setStream(null);
      setProblem("unavailable");
    };
    const track = stream.getVideoTracks()[0];
    track?.addEventListener("ended", lost);

    const canvas = document.createElement("canvas");
    const context = canvas.getContext("2d", { willReadFrequently: true });
    let timer: ReturnType<typeof setTimeout>;
    const read = () => {
      if (context && element.videoWidth > 0) {
        // Small enough to read several times a second on a modest phone.
        const scale = Math.min(1, 640 / element.videoWidth);
        canvas.width = Math.round(element.videoWidth * scale);
        canvas.height = Math.round(element.videoHeight * scale);
        context.drawImage(element, 0, 0, canvas.width, canvas.height);
        const image = context.getImageData(0, 0, canvas.width, canvas.height);
        const found = jsQR(image.data, image.width, image.height, {
          inversionAttempts: "dontInvert",
        });
        if (found?.data) latest.current(found.data);
      }
      timer = setTimeout(read, 200);
    };
    read();

    return () => {
      clearTimeout(timer);
      track?.removeEventListener("ended", lost);
      stop(stream);
      element.srcObject = null;
    };
  }, [stream]);

  async function start() {
    setProblem(null);
    if (!window.isSecureContext || !navigator.mediaDevices?.getUserMedia) {
      setProblem("insecure");
      return;
    }
    setOpening(true);
    try {
      const opened = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: "environment" },
        audio: false,
      });
      if (shown.current) setStream(opened);
      else stop(opened);
    } catch (error) {
      setProblem(
        error instanceof DOMException && error.name === "NotAllowedError" ? "denied" : "unavailable",
      );
    } finally {
      setOpening(false);
    }
  }

  return (
    <div className="space-y-2">
      <video
        ref={video}
        muted
        playsInline
        aria-label="Camera: point it at the ticket's QR code"
        hidden={!stream}
        className="aspect-square w-full rounded-card bg-soft object-cover"
      />
      {stream ? (
        <button type="button" className={button.quiet} onClick={() => setStream(null)}>
          Turn camera off
        </button>
      ) : (
        <button
          type="button"
          className={`${button.primary} w-full`}
          disabled={opening}
          onClick={start}
        >
          Scan with the camera
        </button>
      )}
      <p role="alert" className="text-sm text-danger empty:hidden">
        {problem ? cameraProblems[problem] : null}
      </p>
    </div>
  );
}

type Answer = DoorState & { n: number; byName?: boolean };

export function Door({
  eventId,
  guests,
  tally,
}: {
  eventId: string;
  guests: Guest[];
  /** "3 of 12 in". */
  tally: string;
}) {
  // Without scripts the forms post to these and the page shows the answer.
  const [posted, post, posting] = useActionState<DoorState, FormData>(checkIn, {});
  const [named, sendName, naming] = useActionState<DoorState, FormData>(checkInGuest, {});
  const [answer, setAnswer] = useState<Answer | null>(null);
  const [seenName, setSeenName] = useState(named);
  const [pending, startTransition] = useTransition();
  const busy = useRef(false);
  const seen = useRef(new Map<string, number>());
  const box = useRef<HTMLInputElement>(null);
  const panel = useRef<HTMLDivElement>(null);

  // A name checked in takes the panel over from whatever a ticket said before.
  if (named !== seenName) {
    setSeenName(named);
    if (named.result) setAnswer({ ...named, n: (answer?.n ?? 0) + 1, byName: true });
  }

  const state = answer ?? (posted.result ? posted : named);
  const result = state.result;

  // The list is below the camera: bring the answer into view.
  useEffect(() => {
    if (answer?.byName) panel.current?.scrollIntoView({ block: "nearest" });
  }, [answer]);

  const send = useCallback(
    (typed: string) => {
      if (busy.current) return;
      busy.current = true;
      const data = new FormData();
      data.set("event_id", eventId);
      data.set("code", typed);
      startTransition(async () => {
        let next: DoorState;
        try {
          // Not even tried without a connection: there is no offline check-in.
          next = navigator.onLine
            ? await checkIn({}, data)
            : { result: refused("offline"), code: typed };
        } catch (error) {
          unstable_rethrow(error);
          next = { result: refused("offline"), code: typed };
        }
        busy.current = false;
        const kind = next.result?.kind;
        navigator.vibrate?.(kind === "in" ? 100 : [80, 60, 80]);
        if (box.current) box.current.value = next.code ?? "";
        startTransition(() => setAnswer((last) => ({ ...next, n: (last?.n ?? 0) + 1 })));
      });
    },
    [eventId],
  );

  const scanned = useCallback(
    (text: string) => {
      const code = ticketCode(text) ?? text;
      if (!freshScan(seen.current, code, performance.now())) return;
      // One at a time; a second ticket is read again once the first is done.
      if (busy.current) seen.current.delete(code);
      else send(code);
    },
    [send],
  );

  const submit = (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    send(box.current?.value ?? "");
  };

  return (
    <>
      <div className="space-y-4">
        <div ref={panel} role="status" aria-live="assertive" aria-atomic="true">
          {pending || naming || posting ? (
            <p className="rounded-card border border-hairline px-4 py-6 text-center">Checking…</p>
          ) : result ? (
            <ResultPanel key={answer?.n ?? 0} result={result} />
          ) : null}
        </div>

        <Scanner onCode={scanned} />

        <form action={post} onSubmit={submit} className="space-y-2">
          <input type="hidden" name="event_id" value={eventId} />
          <label htmlFor="code" className="block text-xs font-medium text-ink2">
            Or type the ticket code
          </label>
          <div className="flex gap-2">
            <input
              ref={box}
              id="code"
              name="code"
              required
              maxLength={64}
              autoCapitalize="characters"
              autoComplete="off"
              autoCorrect="off"
              spellCheck={false}
              defaultValue={posted.code ?? ""}
              className={`${input} min-w-0 flex-1 font-mono`}
            />
            <button type="submit" className={button.quiet} disabled={pending}>
              Check in
            </button>
          </div>
        </form>
      </div>

      <section aria-labelledby="guests" className="space-y-2">
        <h2 id="guests" className="font-serif text-[28px] leading-tight">
          {tally}
        </h2>
        {guests.length === 0 ? (
          <Empty>Nobody has taken a place.</Empty>
        ) : (
          <DoorGuests eventId={eventId} guests={guests} action={sendName} />
        )}
      </section>
    </>
  );
}
