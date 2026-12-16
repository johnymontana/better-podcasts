"""Count evidence for one analysis set at a time.

The resolver owns eligibility, including corrections. Both sets select at most one
publisher-backed hypothesis per mention. Headline requires an unambiguous match.
Broader adds the highest score >= 0.65 with a lead >= 0.15 over any runner-up.
These scores are selection rules, not probabilities. Only associations marked
resolved can establish agreement, even in the broader comparison.

Post and reply IDs below are HN item numbers. Use item_url for source links.
Contributor IDs use the graph's capture-specific keys. A contributor's list spans
all their posts. Sensitivity removes every list tied for the most distinct shows
and recomputes the entire ranking, including Jaccard denominators.
"""

from collections import Counter, defaultdict
from itertools import combinations
from typing import Literal

from .contracts import (
    Candidate, Capture, Extraction, Pair, Projection, Record, Resolution, Stance,
    stable_id, validate_extractions,
)

AnalysisSet = Literal["headline", "broader"]
Outcome = Literal[
    "unavailable", "no_match", "missing_author", "self_reply", "unresolved",
    "mixed", "neutral", "unclear", "agree", "disagree",
]


def item_url(hn_id: int) -> str:
    return f"https://news.ycombinator.com/item?id={hn_id}"


class PostStance(Record):
    hn_id: int
    contributor_id: str | None
    stance: Stance | Literal["mixed"]
    resolved: bool
    mention_ids: list[str]


class Reply(Record):
    parent_id: int
    reply_id: int
    outcome: Outcome


class Discussion(Record):
    target_id: str
    posts: int
    contributors: int
    stances: dict[str, int]
    direct_replies: int
    on_target_replies: int
    agreements: int
    disagreements: int
    comparable_replies: int
    excluded: dict[str, int]
    sources: list[PostStance]
    replies: list[Reply]


class Support(Record):
    contributor_id: str
    left_posts: list[int]
    right_posts: list[int]


class Recommendation(Pair):
    jaccard: float
    support: list[Support]


class Measures(Record):
    analysis_set: AnalysisSet
    total_mentions: int
    included_mentions: int
    shows: list[Discussion]
    episodes: list[Discussion]
    recommenders: int
    supporters: dict[str, int]
    links: list[Recommendation]
    longest_list_size: int
    excluded_contributors: list[str]
    without_longest: list[Recommendation]

    @property
    def projection(self) -> Projection:
        """All selected shows, including isolates, and pairs in stable ID order."""
        return Projection(show_ids=sorted(self.supporters), pairs=[
            Pair(left=r.left, right=r.right, weight=r.weight)
            for r in sorted(self.links, key=lambda r: (r.left, r.right))
        ])


def _outcome(parent: PostStance, reply: PostStance | None, available: bool) -> Outcome:
    # One reason per excluded comparison, in precedence order. Both original
    # post-level stances remain available in Discussion.sources.
    if not available:
        return "unavailable"
    if reply is None:
        return "no_match"
    if parent.contributor_id is None or reply.contributor_id is None:
        return "missing_author"
    if parent.contributor_id == reply.contributor_id:
        return "self_reply"
    if not parent.resolved or not reply.resolved:
        return "unresolved"
    for reason in ("mixed", "neutral", "unclear"):
        if reason in (parent.stance, reply.stance):
            return reason
    return "agree" if parent.stance == reply.stance else "disagree"


def _discussion(target_id: str, posts: dict[int, PostStance],
                children: dict[int, list[int]], available: set[int]) -> Discussion:
    replies = [
        Reply(parent_id=parent, reply_id=child,
              outcome=_outcome(source, posts.get(child), child in available))
        for parent, source in posts.items() for child in sorted(children.get(parent, []))
    ]
    counts = Counter(r.outcome for r in replies)
    stances = Counter(p.stance for p in posts.values())
    return Discussion(
        target_id=target_id, posts=len(posts),
        contributors=len({p.contributor_id for p in posts.values() if p.contributor_id}),
        stances={s: stances[s] for s in ("positive", "critical", "neutral", "unclear", "mixed")},
        direct_replies=len(replies),
        on_target_replies=len(replies) - counts["no_match"] - counts["unavailable"],
        agreements=counts["agree"], disagreements=counts["disagree"],
        comparable_replies=counts["agree"] + counts["disagree"],
        excluded={k: v for k, v in sorted(counts.items()) if k not in ("agree", "disagree")},
        sources=list(posts.values()), replies=replies,
    )


def _recommendations(show_ids: list[str], lists: dict[str, dict[str, list[int]]]
                     ) -> tuple[dict[str, int], list[Recommendation]]:
    supporters = dict.fromkeys(show_ids, 0)
    pairs = defaultdict(list)
    for author, shows in sorted(lists.items()):
        for show in shows:
            supporters[show] += 1
        for left, right in combinations(sorted(shows), 2):
            pairs[left, right].append(Support(
                contributor_id=author, left_posts=shows[left], right_posts=shows[right],
            ))
    links = []
    for (left, right), support in pairs.items():
        weight = len(support)
        union = supporters[left] + supporters[right] - weight
        links.append(Recommendation(left=left, right=right, weight=weight,
                                    jaccard=weight / union, support=support))
    links.sort(key=lambda link: (-link.weight, link.left, link.right))
    return supporters, links


def measure(capture: Capture, extractions: list[Extraction], resolution: Resolution, *,
            analysis_set: AnalysisSet = "headline") -> Measures:
    """Rank targets by posts then known contributors, links by shared supporters.

    Ties break by ascending stable ID. Mention coverage counts spans before
    grouping. Stance counts use posts per target, including unnamed authors.
    Direct replies include unavailable child positions. Only matching replies
    address the target. Reply counts across different targets may overlap.
    """
    if analysis_set not in ("headline", "broader"):
        raise ValueError("Unknown analysis set")
    extractions = resolution.effective(extractions)
    mentions = validate_extractions(capture, extractions)
    resolution.validate_against(mentions)
    if any(e.status == "failed" for e in extractions) or any(i.state == "failed" for i in capture.items):
        raise ValueError("Incomplete capture or extraction")

    selected = {c.mention_id: c for c in resolution.candidates if getattr(c, analysis_set)}
    corrected = {c.mention_id: c.stance for c in resolution.corrections if c.stance}
    grouped: dict[str, dict[int, list[Candidate]]] = defaultdict(lambda: defaultdict(list))
    for result in extractions:
        for mention in result.mentions:
            choice = selected.get(capture.mention_id(result.hn_id, mention))
            if choice:
                grouped[choice.target_id][result.hn_id].append(choice)

    children = defaultdict(list)
    authors = {}
    available = set()
    for item in capture.items:
        if item.parent_id is not None:
            children[item.parent_id].append(item.hn_id)
        if item.state == "available":
            available.add(item.hn_id)
        if item.author:
            authors[item.hn_id] = stable_id("contributor", capture.digest, item.author)

    tables = {"show": [], "episode": []}
    for target in resolution.targets:
        if target.id not in grouped:
            continue
        posts = {}
        for hn_id, choices in sorted(grouped[target.id].items()):
            ids = sorted(c.mention_id for c in choices)
            stances = {corrected.get(key, mentions[key].stance) for key in ids}
            posts[hn_id] = PostStance(
                hn_id=hn_id, contributor_id=authors.get(hn_id),
                stance=stances.pop() if len(stances) == 1 else "mixed",
                resolved=any(c.status == "resolved" for c in choices), mention_ids=ids,
            )
        tables[target.kind].append(_discussion(target.id, posts, children, available))
    for rows in tables.values():
        rows.sort(key=lambda row: (-row.posts, -row.contributors, row.target_id))

    show_ids = sorted(row.target_id for row in tables["show"])
    lists = defaultdict(dict)
    for row in tables["show"]:
        for post in row.sources:
            if post.contributor_id and post.stance == "positive":
                lists[post.contributor_id].setdefault(row.target_id, []).append(post.hn_id)
    longest = max(map(len, lists.values()), default=0)
    excluded = sorted(k for k, v in lists.items() if len(v) == longest)
    shorter = {k: v for k, v in lists.items() if len(v) < longest}
    supporters, links = _recommendations(show_ids, lists)
    _, without_longest = _recommendations(show_ids, shorter)
    return Measures(
        analysis_set=analysis_set, total_mentions=len(mentions), included_mentions=len(selected),
        shows=tables["show"], episodes=tables["episode"],
        recommenders=len(lists), supporters=supporters, links=links,
        longest_list_size=longest, excluded_contributors=excluded, without_longest=without_longest,
    )
