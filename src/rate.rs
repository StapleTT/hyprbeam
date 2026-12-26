//! Finds the bitrate the network can carry, from when each frame was sent and when the browser had it.
//!
//! A full link shows as a queue: every frame has to wait for the ones before it. The shortest wait of the recent frames is
//! what counts, because a lost packet delays only its own frame, however often that happens. How long a frame itself takes
//! says little: on a slow link, a large one takes long without any queue.
//!
//! Wireless links also pause for a moment now and then. That leaves a queue too, but one that then empties at full speed, so
//! the bitrate only goes down when frames kept coming slowly.
//!
//! A higher bitrate costs delay even on a link that is not full: each frame takes longer to arrive and to decode. A viewer
//! that asks for `auto` gets as much as that is worth.
use std::collections::{BTreeMap, VecDeque};

pub const START: u64 = 20_000_000;
pub const MAX: u64 = 50_000_000;
const MIN: u64 = 1_000_000;
/// With `auto`, only a full link leads to less than this, never the delay of a frame. NVENC's pictures get visibly worse below.
const GOOD: u64 = START;
/// And more than this makes hardly any difference to see. A noisy scene has an SSIM of 0.848 at 50 Mbps, 0.876 at 110 and 0.883 at 150.
const BEST: u64 = 100_000_000;
/// What the size of the frames may add to their delay with `auto`, in the middle of ...
const WORTH: u64 = 6 * MS;
/// ... and this is too much. Between the two, the bitrate stays as it is.
const TOO_MUCH: u64 = 8 * MS;
/// How long to remember that a picture needs a bitrate because its frames get no smaller.
const NEEDED_AGE: u64 = 10_000 * MS;
/// Large frames to look at for that, a quarter of a second of them.
const LOOK: usize = 15;

const MS: u64 = 1_000_000; // times are in nanoseconds
/// Queueing delay that means the link is full.
const FULL: u64 = 30 * MS;
/// Queueing delay below which the bitrate may rise.
const FREE: u64 = 15 * MS;
/// Frames this recent tell the current queueing delay.
const RECENT: u64 = 150 * MS;
/// But never judge by fewer frames than this, however old: on a badly overloaded link they come rarely.
const FEWEST: usize = 4;
/// Time over which speed is measured.
const SPAN: u64 = 300 * MS;
/// Silence that means more than a pause.
const SILENT: u64 = 200 * MS;
/// Queueing delay at which emptying the queue would take too long, so that starting over is better.
const HOPELESS: u64 = 400 * MS;
/// A new start has to wait for the same queue, so the next one only comes after this long.
const PATIENCE: u64 = 3_000 * MS;
/// Complete frames that the browser may have, including the one it is decoding. A second one waiting made Firefox slower.
const UNDECODED: u32 = 1;
/// Some decoders give up a picture only once they got the next one or more. What is still missing when nothing was sent,
/// received or decoded for this long is held back, not waiting.
const QUIET: u64 = 80 * MS;
/// Without a pause in the picture there is no such moment, so make one after this many frames.
const PAUSE_AFTER: u32 = 20;
const PAUSE: u64 = 130 * MS;
/// More than this is a decoder that is merely slow.
const MOST_HELD: u32 = 4;
const RAISE_EVERY: u64 = 250 * MS;
/// How long to remember where the link was full.
const CEILING_AGE: u64 = 20_000 * MS;
/// The shortest round trip is remembered per second, for this many seconds.
const BASE_SECONDS: usize = 20;

struct Arrival {
    at: u64,
    /// How long the frame had to wait for those before it.
    waited: u64,
    /// How long it took after that.
    took: u64,
    bytes: u64,
}

pub struct Rate {
    target: u64,
    /// The viewer wants no more than this.
    most: u64,
    /// Sent but not yet arrived: time sent and size, by sequence.
    on_the_way: BTreeMap<u32, (u64, u64)>,
    arrivals: VecDeque<Arrival>,
    sent: VecDeque<(u64, u64)>,
    /// Shortest round trip in each recent second.
    round_trips: VecDeque<(u64, u64)>,
    /// What to go back to quickly after a pause.
    normal: u64,
    /// Speed of the link when it was last full, and when that was.
    ceiling: Option<(u64, u64)>,
    /// After lowering, the queue needs time to empty before it says anything new.
    settled: u64,
    /// Queueing delay when that was last looked at.
    queue: u64,
    raised: u64,
    /// Until then, the queue given up last may still be in the way.
    restarting: u64,
    /// Nothing gets through, so more frames would only have to wait until then.
    held_back: u64,
    /// Sequence of the frame to be sent next.
    next: u32,
    /// All frames before this one are decoded or given up.
    decoded: u32,
    /// Frames that the decoder holds back.
    held: u32,
    /// When the browser last decoded something.
    decoded_at: u64,
    /// Sequence before which to pause.
    pause_before: u32,
    /// What large frames cost, if the viewer wants that to decide about `most`.
    auto: Option<Costs>,
    /// Frames per second that the viewer wants.
    pub fps: u32,
}

#[derive(Default)]
struct Costs {
    /// Frames that arrived but are not decoded, by sequence: when, how long that took, and their size.
    arrived: BTreeMap<u32, (u64, u64, u64)>,
    /// How long recent ones took to arrive and then to decode, and their size.
    recent: Vec<(u64, u64, u64)>,
    /// Shortest usual time to decode one since the last key frame. More than that comes from the bitrate.
    decode: Option<u64>,
    /// What the bitrate should not go below, because the frames would not get smaller, and when that was seen.
    needed: Option<(u64, u64)>,
}

impl Costs {
    /// A usual frame: how long it took to arrive, how much longer than a small one to decode, and its size.
    fn usual(&mut self) -> Option<(u64, u64, u64)> {
        if self.recent.len() < LOOK {
            return None;
        }
        let middle = |of: fn(&(u64, u64, u64)) -> u64| {
            let mut all: Vec<_> = self.recent.iter().map(of).collect();
            *all.select_nth_unstable(LOOK / 2).1
        };
        let (arrive, decode, bytes) = (middle(|f| f.0), middle(|f| f.1), middle(|f| f.2));
        self.recent.clear();
        let least = self.decode.map_or(decode, |least| least.min(decode));
        self.decode = Some(least);
        Some((arrive, decode - least, bytes))
    }
}

impl Rate {
    /// `most` is what the viewer wants at most, or nothing for `auto`.
    pub fn new(most: Option<u64>, fps: u32) -> Self {
        let auto = most.is_none().then(Costs::default);
        let most = most.unwrap_or(GOOD).clamp(MIN, MAX);
        Self {
            target: START.min(most),
            most,
            on_the_way: BTreeMap::new(),
            arrivals: VecDeque::new(),
            sent: VecDeque::new(),
            round_trips: VecDeque::new(),
            normal: START.min(most),
            ceiling: None,
            settled: 0,
            queue: 0,
            raised: 0,
            restarting: 0,
            held_back: 0,
            next: 0,
            decoded: 0,
            held: 0,
            decoded_at: 0,
            pause_before: PAUSE_AFTER,
            auto,
            fps,
        }
    }

    /// Bitrate to encode at now, in bits per second.
    pub fn target(&self) -> u64 {
        self.target
    }

    /// How long frames had to wait when the bitrate was last lowered, in nanoseconds.
    pub fn queue(&self) -> u64 {
        self.queue
    }

    /// Whether the browser is so far behind that everything on its way should be given up.
    pub fn hopeless(&self, now: u64) -> bool {
        now >= self.restarting && self.on_the_way.values().next().is_some_and(|s| now - s.0 > self.base() + HOPELESS)
    }

    /// `round_trip` is what QUIC measured last, for a single packet.
    pub fn sent(&mut self, now: u64, sequence: u32, bytes: usize, round_trip: u64) {
        let second = now / (1000 * MS);
        match self.round_trips.back_mut() {
            Some(last) if last.0 == second => last.1 = last.1.min(round_trip),
            _ => self.round_trips.push_back((second, round_trip)),
        }
        while self.round_trips.front().is_some_and(|f| f.0 + (BASE_SECONDS as u64) < second) {
            self.round_trips.pop_front();
        }
        // Before that many frames the decoder may still be starting.
        if self.next >= self.pause_before
            && self.on_the_way.is_empty()
            && self.arrivals.back().is_some_and(|a| now > a.at.max(self.decoded_at) + QUIET)
        {
            self.held = (self.next - self.decoded).min(MOST_HELD);
        }
        self.sent.push_back((now, bytes as u64));
        while self.sent.front().is_some_and(|s| s.0 + SPAN < now) {
            self.sent.pop_front();
        }
        self.on_the_way.insert(sequence, (now, bytes as u64));
        self.next = sequence + 1;

        // On a link that suddenly became slow, it takes long until enough frames have arrived to tell. A lost packet takes
        // another round trip, and a wireless link may pause, so only later than that is a frame overdue, and only several at
        // once mean a queue.
        let Some(&(at, _)) = self.on_the_way.values().nth(FEWEST - 1) else {
            return;
        };
        if now - at > 2 * self.base() + 2 * FULL {
            self.held_back = now + self.base() + PAUSE;
        }
        if now - at > 2 * self.base() + SILENT && now >= self.settled.max(self.restarting) {
            // The link was busy ever since that frame was sent. It may also just have paused, so this is no ceiling.
            let bytes: u64 = self.arrivals.iter().filter(|a| a.at > at).map(|a| a.bytes).sum();
            self.lower(now, now - at - self.base(), bytes * 8 * 1000 / ((now - at) / MS), 4);
        }
    }

    pub fn arrived(&mut self, now: u64, sequence: u32) {
        let Some((at, bytes)) = self.on_the_way.remove(&sequence) else { return };
        self.held_back = 0;
        let waited = self.arrivals.back().map_or(0, |a| a.at.saturating_sub(at + self.base()));
        let took = now.saturating_sub(at + self.base() + waited);
        // Smaller frames than the bitrate allows do not tell what it costs.
        let is_busy = self.is_busy();
        if let Some(auto) = &mut self.auto
            && is_busy
        {
            auto.arrived.insert(sequence, (now, waited + took, bytes));
        }
        self.arrivals.push_back(Arrival {
            at: now,
            waited,
            took,
            bytes,
        });
        while self.arrivals.len() > FEWEST && self.arrivals[0].at + SPAN < now {
            self.arrivals.pop_front();
        }
        if self.arrivals.len() < FEWEST {
            return;
        }
        let recent = self.arrivals.iter().rev().enumerate();
        let recent = recent.filter(|(i, a)| *i < FEWEST || a.at + RECENT >= now).map(|(_, a)| a.waited);
        self.judge(now, recent.min().unwrap());
    }

    fn judge(&mut self, now: u64, queue: u64) {
        if now < self.settled {
            return;
        }
        if queue > FULL && queue < self.queue * 9 / 10 {
            // Emptying already; a lower bitrate would only waste the link.
            self.queue = queue;
            self.settled = now + SPAN / 3;
        } else if queue > FULL {
            let speed = self.speed();
            if speed * 8 / 10 < self.target {
                self.lower(now, queue, speed, 2);
            }
        } else if queue < FREE && now >= self.raised + RAISE_EVERY {
            self.raise(now);
        }
    }

    /// How fast the link was lately, from the frames that kept it busy: others are too small to tell. Without the one that took
    /// longest, which may have met a pause. If none are left, there is no limit to be seen.
    fn speed(&self) -> u64 {
        let busy = self.arrivals.iter().filter(|a| a.waited > 0 || a.took > FULL).map(|a| (a.took, a.bytes));
        let longest = busy.clone().max().unwrap_or_default();
        let (time, bytes) = busy.fold((0, 0), |sum, a| (sum.0 + a.0, sum.1 + a.1));
        if bytes == longest.1 {
            return u64::MAX / 8;
        }
        (bytes - longest.1) * 8 * 1_000_000 / ((time - longest.0) / 1000).max(1)
    }

    /// The browser has decoded this frame.
    pub fn decoded(&mut self, now: u64, sequence: u32) {
        self.decoded_at = now;
        if let Some(auto) = &mut self.auto
            && let Some((at, took, bytes)) = auto.arrived.remove(&sequence)
        {
            auto.arrived = auto.arrived.split_off(&sequence);
            // A decoder that holds frames back says when the next one came, not how long it took.
            let decode = if self.held == 0 { now.saturating_sub(at) } else { 0 };
            auto.recent.push((took, decode, bytes));
            if let Some((arrive, decode, bytes)) = auto.usual() {
                self.weigh(now, arrive, decode, bytes);
            }
        }
        self.decoded = self.decoded.max(sequence.saturating_add(1)).min(self.next);
    }

    /// Decide what `auto` allows, from a usual frame.
    fn weigh(&mut self, now: u64, arrive: u64, decode: u64, bytes: u64) {
        let Some(auto) = &mut self.auto else { return };
        // A busy picture has a least size. With a lower bitrate such frames get fewer, not smaller, so they get what they need, as
        // long as the link has time to spare between them.
        let needs = (bytes * 8 * self.fps as u64).min(bytes * 8 * 700_000_000 / arrive.max(1)).min(BEST);
        if needs > self.target * 13 / 10 {
            // More than encoders usually exceed the bitrate by.
            auto.needed = Some((needs, now));
            self.most = self.most.max(needs);
            return;
        }
        let least = auto.needed.filter(|n| now < n.1 + NEEDED_AGE).map_or(GOOD, |n| n.0.max(GOOD));
        let cost = arrive + decode;
        let worth = (self.target as u128 * WORTH as u128 / cost.max(1) as u128).min(BEST as u128) as u64;
        if cost < WORTH {
            self.most = self.most.max(worth);
        } else if cost < TOO_MUCH {
            self.most = self.target.max(least);
        } else {
            // In small steps, as nobody should see them.
            self.most = worth.max(self.target * 9 / 10).max(least);
            if self.target > self.most {
                self.target = self.most;
                self.queue = 0; // the link is not full
            }
        }
    }

    /// A key frame may be the start of a picture of another size, which takes another time to decode.
    pub fn key_frame(&mut self) {
        if let Some(auto) = &mut self.auto {
            *auto = Costs::default();
        }
    }

    /// The browser's decoder failed, and the next one may behave differently.
    pub fn decoder_restarted(&mut self) {
        self.held = 0;
        self.pause_before = self.next + PAUSE_AFTER;
    }

    /// Until when another frame would only have to wait; 0 if it would not. That is when nothing gets through, or when the
    /// browser has more frames than it can decode right now. Those that still wait for an earlier one to arrive do not count.
    pub fn busy_until(&self) -> u64 {
        let complete = self.on_the_way.keys().next().map_or(self.next, |s| *s);
        if complete.saturating_sub(self.decoded) > self.held + UNDECODED {
            self.sent.back().map_or(0, |s| s.0) + self.base() + PAUSE
        } else if self.next == self.pause_before {
            self.sent.back().map_or(0, |s| s.0 + self.base()).max(self.decoded_at) + PAUSE
        } else {
            self.held_back
        }
    }

    /// Frames that the browser's decoder holds back.
    pub fn held(&self) -> u32 {
        self.held
    }

    /// Everything on its way was given up.
    pub fn abandoned(&mut self, now: u64) {
        self.on_the_way.clear();
        self.held_back = 0;
        self.decoded = self.next;
        self.restarting = now + PATIENCE;
        // Usually the bitrate was lowered already, and only the queue from before that is in the way.
        self.lower(now, HOPELESS, 0, 2);
        self.arrivals.clear();
    }

    /// Whether the picture needs the present bitrate.
    fn is_busy(&self) -> bool {
        let used = self.sent.iter().map(|s| s.1).sum::<u64>() * 8 * 1000 / (SPAN / MS);
        used >= self.target * 7 / 10
    }

    fn base(&self) -> u64 {
        self.round_trips.iter().map(|f| f.1).min().unwrap_or(0)
    }

    /// Go below the `speed` of the link, so that the queue empties. If the bitrate is below already, only time helps. The
    /// speed may be measured wrong, so one step divides the bitrate by `most` at most.
    fn lower(&mut self, now: u64, queue: u64, speed: u64, most: u64) {
        let measured = self.speed();
        if measured * 8 / 10 < self.target {
            self.ceiling = Some((measured, now));
            self.normal = START.min(self.most);
        } else {
            self.normal = self.normal.max(self.target);
        }
        self.target = (speed * 8 / 10).clamp(self.target / most, self.target).max(MIN);
        self.settled = now + SPAN;
        self.queue = queue;
        self.raised = self.settled;
    }

    fn raise(&mut self, now: u64) {
        self.raised = now;
        // Back to normal quickly, whatever the picture needs now: the next one may need more.
        let normal = self.ceiling.map_or(self.normal, |(speed, _)| self.normal.min(speed * 85 / 100));
        if self.target < normal {
            self.target = (self.target * 3 / 2).min(normal);
            return;
        }
        // A picture that does not need the present bitrate says nothing about whether the link could carry more.
        if !self.is_busy() {
            return;
        }
        // Careful around the speed that was too much before. Well past it, the link has become faster.
        let near = self
            .ceiling
            .is_some_and(|(speed, at)| at + CEILING_AGE > now && self.target < speed * 110 / 100);
        // With `auto`, the frames have told already that more is possible.
        let step = match (near, &self.auto) {
            (true, _) => 101,
            (false, None) => 108,
            (false, Some(_)) => 120,
        };
        self.target = (self.target * step / 100).min(self.most);
        if self.ceiling.is_some_and(|(speed, _)| self.target > speed * 110 / 100) {
            self.ceiling = None;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const FRAME: u64 = 1_000_000_000 / 60;

    /// A link that sends one byte after the other, with an endless queue in front.
    struct Link {
        speed: fn(second: f64) -> u64,
        round_trip: u64,
        /// Every so many frames, one arrives this much later.
        lossy: Option<(u32, u64)>,
        /// Bitrate the picture would need for full quality.
        demand: u64,
        /// Bytes that a frame has at least, however low the bitrate.
        least: u64,
        /// What the viewer wants.
        most: Option<u64>,
        fps: u64,
    }

    impl Default for Link {
        fn default() -> Self {
            Self {
                speed: |_| 500_000_000,
                round_trip: MS,
                lossy: None,
                demand: MAX,
                least: 0,
                most: Some(MAX),
                fps: 60,
            }
        }
    }

    /// Outcome of each second: average target, and the longest delay beyond the round trip.
    fn play(link: Link, seconds: u64) -> Vec<(u64, u64)> {
        let fps = link.fps;
        let frame = 1_000_000_000 / fps;
        let mut rate = Rate::new(link.most, fps as u32);
        let mut arriving: BTreeMap<(u64, u32), ()> = BTreeMap::new();
        let (mut free_at, mut paid) = (0, 0);
        let mut result = vec![];
        let (mut targets, mut worst) = (0, 0);
        let mut started_over = false;
        let mut sequence = 0;
        for number in 0..(seconds * fps) as u32 {
            // Starts late, because time zero is special to nobody and should stay that way.
            let now = 5_000 * MS + number as u64 * frame;
            while let Some(((at, arrived), ())) = arriving.pop_first() {
                if at > now {
                    arriving.insert((at, arrived), ());
                    break;
                }
                rate.arrived(at, arrived);
                rate.decoded(at, arrived);
            }
            if rate.hopeless(now) {
                rate.abandoned(now);
                arriving.clear();
                free_at = now;
                assert!(!started_over || number as u64 > 5 * fps, "gave up twice in a row");
                started_over = true;
            }
            targets += rate.target();
            if number as u64 % fps == fps - 1 {
                result.push((targets / fps, worst / MS));
                (targets, worst) = (0, 0);
            }
            // As the pipeline does: a frame over its share of the bitrate makes the next one wait.
            if now + frame < paid || now < rate.busy_until() {
                continue;
            }
            let bytes = (rate.target().min(link.demand) / 8 / fps).max(link.least);
            paid = now.max(paid) + (bytes * 8 * 1_000_000_000 / (rate.target() * 11 / 10)).max(frame * 15 / 16);
            rate.sent(now, sequence, bytes as usize, link.round_trip);
            free_at = free_at.max(now);
            let mut left = bytes * 8 * 1000; // thousandths of a bit, so that a step of a microsecond counts
            while left > 0 {
                let speed = (link.speed)((free_at - 5_000 * MS) as f64 / 1e9);
                let step = (left * 1_000_000 / speed).clamp(1_000, MS / 10);
                left = left.saturating_sub(speed * step / 1_000_000);
                free_at += step;
            }
            let late = link.lossy.map_or(0, |(every, by)| if sequence % every == 0 { by } else { 0 });
            arriving.insert((free_at + link.round_trip + late, sequence), ());
            sequence += 1;
            worst = worst.max(free_at - now);
        }
        result
    }

    #[test]
    fn settles_below_a_slow_link() {
        for (megabits, fps) in [3, 8, 15].into_iter().flat_map(|m| [(m, 60), (m, 120)]) {
            let speed: fn(f64) -> u64 = match megabits {
                3 => |_| 3_000_000,
                8 => |_| 8_000_000,
                _ => |_| 15_000_000,
            };
            let seconds = play(
                Link {
                    speed,
                    round_trip: 10 * MS,
                    fps,
                    ..Link::default()
                },
                20,
            );
            for (target, delay) in &seconds[6..] {
                assert!(*target > megabits * 600_000, "wastes the {megabits} Mbps link at {fps} fps: {seconds:?}");
                assert!(
                    *target < megabits * 1_050_000 && *delay < 100,
                    "overfills the {megabits} Mbps link at {fps} fps: {seconds:?}"
                );
            }
        }
    }

    #[test]
    fn large_frames_are_not_a_queue() {
        // Each frame takes 67 ms on this link, whatever the bitrate.
        let link = Link {
            speed: |_| 20_000_000,
            round_trip: 6 * MS,
            least: 166_000,
            ..Link::default()
        };
        let seconds = play(link, 20);
        for (target, delay) in &seconds[6..] {
            assert!((12_000_000..21_000_000).contains(target) && *delay < 200, "{seconds:?}");
        }
    }

    #[test]
    fn uses_a_fast_link_fully() {
        for fps in [60, 120] {
            let seconds = play(Link { fps, ..Link::default() }, 10);
            assert_eq!(seconds[9].0, MAX, "{fps} fps: {seconds:?}");
        }
    }

    #[test]
    fn stays_below_what_the_viewer_wants() {
        let link = Link {
            most: Some(5_000_000),
            ..Link::default()
        };
        assert!(play(link, 10).iter().all(|s| s.0 == 5_000_000));
        assert_eq!([Rate::new(Some(0), 60).target(), Rate::new(Some(u64::MAX), 60).target()], [MIN, START]);
    }

    #[test]
    fn auto_weighs_quality_against_delay() {
        // What it settles at, and how long a frame of that size takes on the link.
        for (speed, least, most) in [
            ((|_| 1_000_000_000) as fn(f64) -> u64, BEST, BEST),
            (|_| 200_000_000, 60_000_000, 80_000_000),
            (|_| 100_000_000, 30_000_000, 45_000_000),
            (|_| 40_000_000, GOOD, GOOD), // the delay alone never leads to less
        ] {
            let seconds = play(
                Link {
                    speed,
                    most: None,
                    demand: u64::MAX,
                    round_trip: 5 * MS,
                    ..Link::default()
                },
                20,
            );
            assert!(
                seconds[8..].iter().all(|s| (least..=most).contains(&s.0)),
                "{least} to {most}: {seconds:?}"
            );
            assert!(seconds.iter().all(|s| s.0 >= GOOD), "{seconds:?}");
        }
        // But a link that is too slow for it does.
        let link = Link {
            speed: |_| 8_000_000,
            most: None,
            round_trip: 10 * MS,
            ..Link::default()
        };
        assert!(play(link, 20)[6..].iter().all(|s| s.0 < 8_400_000 && s.0 > 4_800_000 && s.1 < 100));
    }

    #[test]
    fn auto_gives_busy_pictures_their_frame_rate() {
        // No frame gets smaller than this, so 20 Mbps would only be enough for 27 of them.
        let link = Link {
            speed: |_| 200_000_000,
            most: None,
            least: 90_000,
            ..Link::default()
        };
        let seconds = play(link, 20);
        assert!(seconds[8..].iter().all(|s| s.0 >= 40_000_000), "{seconds:?}");
    }

    #[test]
    fn auto_counts_what_decoding_costs() {
        // A link without limits, and a decoder that needs 3 ms and another one for every 10 Mbps.
        let mut rate = Rate::new(None, 60);
        for i in 0..1200 {
            let now = 5_000 * MS + i as u64 * FRAME;
            rate.sent(now, i, (rate.target() / 480) as usize, MS);
            rate.arrived(now + MS, i);
            rate.decoded(now + 4 * MS + rate.target() / 10, i);
        }
        assert!((75_000_000..100_000_000).contains(&rate.target()), "{}", rate.target());
    }

    #[test]
    fn ignores_random_loss() {
        // Every sixth frame waits for a packet to be sent again.
        let seconds = play(
            Link {
                round_trip: 80 * MS,
                lossy: Some((6, 100 * MS)),
                ..Link::default()
            },
            10,
        );
        assert!(seconds.windows(2).all(|w| w[1].0 >= w[0].0), "{seconds:?}");
        assert_eq!(seconds[9].0, MAX, "{seconds:?}");
    }

    #[test]
    fn follows_a_link_that_changes() {
        let speed = |second| if (5.0..15.0).contains(&second) { 6_000_000 } else { 60_000_000 };
        let seconds = play(
            Link {
                speed,
                round_trip: 10 * MS,
                ..Link::default()
            },
            45,
        );
        for (target, delay) in &seconds[9..15] {
            // Goes over once, because that is the only way to find the new limit.
            assert!((3_000_000..6_600_000).contains(target) && *delay < 120, "{seconds:?}");
        }
        assert!(seconds[44].0 > 40_000_000, "does not recover: {seconds:?}");
    }

    #[test]
    fn survives_a_drop_with_large_frames() {
        let speed = |second| if second > 5.0 { 8_000_000 } else { 100_000_000 };
        let seconds = play(
            Link {
                speed,
                round_trip: 6 * MS,
                least: 166_000,
                ..Link::default()
            },
            25,
        );
        assert!(seconds[5].1 < 1500, "{seconds:?}");
        for (target, delay) in &seconds[9..] {
            assert!((3_500_000..8_500_000).contains(target) && *delay < 400, "{seconds:?}");
        }
    }

    #[test]
    fn recovers_from_a_pause() {
        // Nothing gets through for 0.15 s, as when a laptop looks for other wireless networks.
        let speed = |second| if (8.0..8.15).contains(&second) { 5_000_000 } else { 300_000_000 };
        let seconds = play(Link { speed, ..Link::default() }, 14);
        assert!(seconds[12].0 > 40_000_000, "{seconds:?}");
    }

    #[test]
    fn short_pauses_leave_no_low_bitrate() {
        // Wireless networks pause for a moment now and then. Most pictures of a desktop need little.
        let short: fn(f64) -> u64 = |second| if second % 3.0 < 0.08 { 1_000 } else { 200_000_000 };
        let long: fn(f64) -> u64 = |second| if second % 3.0 < 0.2 { 1_000 } else { 200_000_000 };
        for (demand, speed) in [500_000, 3_000_000, 12_000_000, MAX].into_iter().flat_map(|d| [(d, short), (d, long)]) {
            let link = Link {
                speed,
                demand,
                round_trip: 3 * MS,
                ..Link::default()
            };
            let seconds = play(link, 30);
            assert!(seconds.iter().all(|s| s.0 >= START * 8 / 10), "needs {demand}: {seconds:?}");
        }
    }

    #[test]
    fn notices_a_slow_decoder() {
        let mut rate = Rate::new(Some(MAX), 60);
        for i in 0..4 {
            rate.sent(5_000 * MS, i, 40_000, MS);
        }
        rate.arrived(5_005 * MS, 1);
        rate.arrived(5_005 * MS, 2);
        rate.arrived(5_005 * MS, 3);
        assert!(rate.busy_until() == 0, "these wait for the first frame, not for the decoder");
        rate.arrived(5_006 * MS, 0);
        assert!(rate.busy_until() > 5_000 * MS);
        rate.decoded(5_007 * MS, 2);
        assert!(rate.busy_until() == 0);
        rate.decoded(5_008 * MS, u32::MAX); // a browser may send anything
        rate.sent(5_010 * MS, 4, 40_000, MS);
        assert!(rate.busy_until() == 0);
    }

    #[test]
    fn learns_what_a_decoder_holds_back() {
        let mut rate = Rate::new(Some(MAX), 60);
        let mut now = 5_000 * MS;
        for i in 0..40 {
            if rate.busy_until() > now {
                now = rate.busy_until(); // the pipeline then sends anyway
            }
            rate.sent(now, i, 40_000, MS);
            rate.arrived(now + 5 * MS, i);
            if i >= 2 {
                rate.decoded(now + 8 * MS, i - 2);
            }
            now += FRAME;
        }
        assert_eq!(rate.held(), 2);
        assert_eq!(rate.busy_until(), 0);
    }

    #[test]
    fn a_slow_decoder_holds_nothing_back() {
        let mut rate = Rate::new(Some(MAX), 60);
        let (mut now, mut done) = (5_000 * MS, 0);
        let mut decoding = VecDeque::new();
        for i in 0..40 {
            // Each frame takes 60 ms, and the first one much longer.
            while decoding.front().is_some_and(|(at, _)| *at <= now.max(rate.busy_until())) {
                let (at, sequence) = decoding.pop_front().unwrap();
                now = now.max(at);
                rate.decoded(at, sequence);
            }
            now = now.max(rate.busy_until());
            rate.sent(now, i, 40_000, MS);
            rate.arrived(now + 5 * MS, i);
            done = done.max(now) + if i == 0 { 300 * MS } else { 60 * MS };
            decoding.push_back((done, i));
            now += FRAME;
        }
        assert_eq!(rate.held(), 0);
    }

    #[test]
    fn does_not_climb_on_an_easy_picture() {
        let seconds = play(
            Link {
                demand: 2_000_000,
                ..Link::default()
            },
            10,
        );
        assert!(seconds.iter().all(|s| s.0 == START), "{seconds:?}");
    }

    #[test]
    fn a_long_pause_is_soon_forgotten() {
        let speed = |second| if (8.0..8.35).contains(&second) { 1_000 } else { 200_000_000 };
        let seconds = play(Link { speed, ..Link::default() }, 14);
        assert!(seconds[8].0 < MAX && seconds[10].0 == MAX, "{seconds:?}");
    }

    #[test]
    fn comes_back_with_an_easy_picture() {
        // Slow for a while, and then too little is sent to tell how fast it is again.
        let link = Link {
            speed: |second| if (2.0..4.0).contains(&second) { 1_000_000 } else { 200_000_000 },
            demand: 2_000_000,
            ..Link::default()
        };
        let seconds = play(link, 40);
        assert!(seconds[3].0 < 5_000_000, "{seconds:?}");
        assert!(seconds[39].0 > 10_000_000, "{seconds:?}");
    }

    #[test]
    fn lowers_when_nothing_arrives() {
        let mut rate = Rate::new(Some(MAX), 60);
        for i in 0..30 {
            rate.sent(5_000 * MS + i as u64 * FRAME, i, 40_000, 5 * MS);
        }
        assert!(rate.target() < START);
        assert!(rate.busy_until() > 5_000 * MS + 29 * FRAME, "more would only have to wait");
        rate.arrived(5_600 * MS, 0);
        assert_eq!(rate.busy_until(), 0);
        // A picture that stood still is not a silent link.
        let mut rate = Rate::new(Some(MAX), 60);
        for i in 0..10 {
            let now = 5_000 * MS + i as u64 * 2_000 * MS;
            rate.sent(now, i, 40_000, 5 * MS);
            rate.arrived(now + 5 * MS, i);
        }
        assert_eq!(rate.target(), START);
    }
}
