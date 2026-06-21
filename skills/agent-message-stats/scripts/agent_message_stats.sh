#!/bin/sh

set -eu

usage_home=${AGENT_MESSAGE_STATS_HOME:-$HOME}
usage_today=${AGENT_MESSAGE_STATS_TODAY:-$(date '+%Y-%m-%d')}
codex_state_rollout_paths=''

if command -v sqlite3 >/dev/null 2>&1 && [ -f "$usage_home/.codex/state_5.sqlite" ]; then
    range_start=$(date -j -v-6d -f '%Y-%m-%d' "$usage_today" '+%s' 2>/dev/null || true)
    range_end=$(date -j -v+1d -f '%Y-%m-%d' "$usage_today" '+%s' 2>/dev/null || true)
    if [ -n "$range_start" ] && [ -n "$range_end" ]; then
        codex_state_rollout_paths=$(
            sqlite3 "$usage_home/.codex/state_5.sqlite" \
                "select rollout_path from threads where updated_at >= $range_start and created_at < $range_end;" \
                2>/dev/null || true
        )
    fi
fi

export AGENT_MESSAGE_STATS_HOME=$usage_home
export AGENT_MESSAGE_STATS_TODAY=$usage_today
export AGENT_MESSAGE_STATS_CODEX_STATE_ROLLOUT_PATHS=$codex_state_rollout_paths

/usr/bin/osascript -l JavaScript <<'JXA'
ObjC.import('Foundation');

const fileManager = $.NSFileManager.defaultManager;

function envValue(name) {
    const value = $.NSProcessInfo.processInfo.environment.objectForKey(name);
    if (!value || value.js === undefined) {
        return '';
    }
    return String(value.js);
}

function intValue(value) {
    if (typeof value !== 'number' || !Number.isFinite(value)) {
        return 0;
    }
    return Math.max(0, Math.trunc(value));
}

function usageValue(usage, names) {
    for (const name of names) {
        if (usage && typeof usage[name] === 'number') {
            return usage[name];
        }
    }
    return 0;
}

function tokenUsage(value) {
    const usage = value || {};
    return {
        input: intValue(usageValue(usage, ['input_tokens', 'input'])),
        cacheRead: intValue(usageValue(usage, ['cached_input_tokens', 'cache_read_input_tokens', 'cacheRead'])),
        cacheCreation: intValue(usageValue(usage, ['cache_creation_input_tokens', 'cacheCreation'])),
        output: intValue(usageValue(usage, ['output_tokens', 'output']))
    };
}

function addUsage(lhs, rhs) {
    return {
        input: lhs.input + rhs.input,
        cacheRead: lhs.cacheRead + rhs.cacheRead,
        cacheCreation: lhs.cacheCreation + rhs.cacheCreation,
        output: lhs.output + rhs.output
    };
}

function zeroUsage() {
    return { input: 0, cacheRead: 0, cacheCreation: 0, output: 0 };
}

function usageTotal(usage) {
    return usage.input + usage.cacheRead + usage.cacheCreation + usage.output;
}

function usageDelta(previous, current) {
    const baseline = previous || zeroUsage();
    return {
        input: Math.max(0, current.input - baseline.input),
        cacheRead: Math.max(0, current.cacheRead - baseline.cacheRead),
        cacheCreation: Math.max(0, current.cacheCreation - baseline.cacheCreation),
        output: Math.max(0, current.output - baseline.output)
    };
}

function codexTokenTotal(usage) {
    return usage.input + usage.output;
}

function claudeTokenTotal(usage) {
    return usage.input + usage.cacheRead + usage.cacheCreation + usage.output;
}

function codexAdjustedTotal(raw, inheritedTotals) {
    if (!inheritedTotals) {
        return raw;
    }
    return {
        input: Math.max(0, raw.input - inheritedTotals.input),
        cacheRead: Math.max(0, raw.cacheRead - inheritedTotals.cacheRead),
        cacheCreation: 0,
        output: Math.max(0, raw.output - inheritedTotals.output)
    };
}

function codexTotalsEqual(lhs, rhs) {
    if (!lhs || !rhs) {
        return !lhs && !rhs;
    }
    return lhs.input === rhs.input && lhs.cacheRead === rhs.cacheRead && lhs.output === rhs.output;
}

function codexTotalsAtLeast(lhs, rhs) {
    return lhs.input >= rhs.input && lhs.cacheRead >= rhs.cacheRead && lhs.output >= rhs.output;
}

function codexTotalsAtMost(lhs, rhs) {
    return lhs.input <= rhs.input && lhs.cacheRead <= rhs.cacheRead && lhs.output <= rhs.output;
}

function codexMinTotals(lhs, rhs) {
    return {
        input: Math.min(lhs.input, rhs.input),
        cacheRead: Math.min(lhs.cacheRead, rhs.cacheRead),
        cacheCreation: 0,
        output: Math.min(lhs.output, rhs.output)
    };
}

function codexTotalDelta(baseline, current) {
    const base = baseline || zeroUsage();
    return {
        input: Math.max(0, current.input - base.input),
        cacheRead: Math.max(0, current.cacheRead - base.cacheRead),
        cacheCreation: 0,
        output: Math.max(0, current.output - base.output)
    };
}

function codexDivergentTotalDelta(rawBaseline, countedBaseline, current) {
    const raw = rawBaseline || zeroUsage();
    const counted = countedBaseline || zeroUsage();
    function delta(rawValue, countedValue, currentValue) {
        if (currentValue >= rawValue) {
            return Math.max(0, currentValue - rawValue);
        }
        return Math.max(0, currentValue - countedValue);
    }
    return {
        input: delta(raw.input, counted.input, current.input),
        cacheRead: delta(raw.cacheRead, counted.cacheRead, current.cacheRead),
        cacheCreation: 0,
        output: delta(raw.output, counted.output, current.output)
    };
}

function codexShouldPreferTotalDelta(rawBaseline, currentTotal, totalDelta, lastDelta, sawDivergentTotals) {
    if (sawDivergentTotals || !rawBaseline) {
        return false;
    }
    return codexTotalsAtLeast(currentTotal, rawBaseline) && codexTotalsAtMost(totalDelta, lastDelta);
}

function normalizeMessage(text) {
    const compact = String(text).trim().replace(/\s+/g, ' ');
    return compact === 'exit' ? '/exit' : compact;
}

function fingerprint(text) {
    return normalizeMessage(text);
}

function parseISODate(value) {
    if (typeof value !== 'string' || value.trim() === '') {
        return null;
    }
    const date = new Date(value);
    return Number.isNaN(date.getTime()) ? null : date;
}

function padNumber(value) {
    const text = String(value);
    return text.length < 2 ? `0${text}` : text;
}

function dayString(date) {
    return `${date.getFullYear()}-${padNumber(date.getMonth() + 1)}-${padNumber(date.getDate())}`;
}

function todayDate() {
    const override = envValue('AGENT_MESSAGE_STATS_TODAY');
    const match = override.match(/^(\d{4})-(\d{2})-(\d{2})$/);
    if (match) {
        return new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]));
    }
    const now = new Date();
    return new Date(now.getFullYear(), now.getMonth(), now.getDate());
}

function recentDays(count) {
    const today = todayDate();
    const days = [];
    for (let offset = count - 1; offset >= 0; offset -= 1) {
        const date = new Date(today);
        date.setDate(today.getDate() - offset);
        days.push(dayString(date));
    }
    return days;
}

function pathJoin() {
    const parts = [];
    for (let index = 0; index < arguments.length; index += 1) {
        if (arguments[index] !== '') {
            parts.push(arguments[index]);
        }
    }
    return parts.join('/').replace(/\/+/g, '/');
}

function fileExists(path) {
    return fileManager.fileExistsAtPath(path);
}

function readText(path) {
    const text = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null);
    return text ? ObjC.unwrap(text) : '';
}

function readJSONLines(path, callback) {
    if (!fileExists(path)) {
        return;
    }
    const text = readText(path);
    for (const line of text.split(/\n/)) {
        if (line.trim() === '') {
            continue;
        }
        try {
            callback(JSON.parse(line));
        } catch (_) {
        }
    }
}

function directoryContents(path) {
    const contents = fileManager.contentsOfDirectoryAtPathError(path, null);
    if (!contents) {
        return [];
    }
    const result = [];
    const items = ObjC.unwrap(contents);
    for (let index = 0; index < items.length; index += 1) {
        result.push(items[index].js);
    }
    return result;
}

function jsonlFilesInDirectory(path) {
    if (!fileExists(path)) {
        return [];
    }
    return directoryContents(path)
        .filter(name => name.endsWith('.jsonl'))
        .map(name => pathJoin(path, name))
        .sort();
}

function recursiveJSONLFiles(path) {
    if (!fileExists(path)) {
        return [];
    }
    const enumerator = fileManager.enumeratorAtPath(path);
    const paths = [];
    let item;
    while (true) {
        item = enumerator.nextObject;
        if (!item || item.js === undefined) {
            break;
        }
        const relative = item.js;
        if (relative.endsWith('.jsonl')) {
            paths.push(pathJoin(path, relative));
        }
    }
    return paths.sort();
}

function messageContentText(content) {
    if (typeof content === 'string') {
        return content;
    }
    if (Array.isArray(content)) {
        return content
            .map(item => item && typeof item.text === 'string' ? item.text : '')
            .join('');
    }
    return '';
}

function firstMatch(text, pattern) {
    const match = text.match(pattern);
    return match ? match[1] : null;
}

function manualClaudeText(text) {
    if (!text || text.startsWith('<local-command-')) {
        return '';
    }
    if (text.startsWith('<command-name>')) {
        const command = firstMatch(text, /<command-name>([\s\S]*?)<\/command-name>/);
        const args = firstMatch(text, /<command-args>([\s\S]*?)<\/command-args>/);
        return [command, args]
            .map(value => value ? value.trim() : '')
            .filter(value => value !== '')
            .join(' ');
    }
    const cleaned = text
        .replace(/<ide_(?:opened_file|selection)>.*?<\/ide_(?:opened_file|selection)>/g, '')
        .trim();
    return cleaned.startsWith('<') ? '' : cleaned;
}

function formatTokenCount(value) {
    if (value >= 1000000) {
        return `${(value / 1000000).toFixed(1)}M`;
    }
    if (value >= 10000) {
        return `${(value / 10000).toFixed(1)}W`;
    }
    if (value >= 1000) {
        return `${(value / 1000).toFixed(1)}K`;
    }
    return String(value);
}

function terminalDisplayWidth(value) {
    return Array.from(String(value)).reduce((width, character) => {
        const codePoint = character.codePointAt(0);
        if (
            (codePoint >= 0x1100 && codePoint <= 0x115F) ||
            (codePoint >= 0x2E80 && codePoint <= 0xA4CF) ||
            (codePoint >= 0xAC00 && codePoint <= 0xD7A3) ||
            (codePoint >= 0xF900 && codePoint <= 0xFAFF) ||
            (codePoint >= 0xFE10 && codePoint <= 0xFE19) ||
            (codePoint >= 0xFE30 && codePoint <= 0xFE6F) ||
            (codePoint >= 0xFF00 && codePoint <= 0xFF60) ||
            (codePoint >= 0xFFE0 && codePoint <= 0xFFE6)
        ) {
            return width + 2;
        }
        return width + 1;
    }, 0);
}

function padRight(value, width) {
    const text = String(value);
    return text + ' '.repeat(Math.max(0, width - terminalDisplayWidth(text)));
}

function formatTableRow(values, widths) {
    const gap = '    ';
    return values.map((value, index) => {
        if (index >= widths.length) {
            return String(value);
        }
        return padRight(value, widths[index]);
    }).join(gap);
}

function emptySourceStats() {
    return { messages: 0, tokens: 0 };
}

function sourceSummary(sourceStats) {
    return `${sourceStats.messages}条 | ${formatTokenCount(sourceStats.tokens)}`;
}

const home = envValue('AGENT_MESSAGE_STATS_HOME') || envValue('HOME');
const targetDays = recentDays(7);
const targetDaySet = new Set(targetDays);
const stats = {};
for (const day of targetDays) {
    stats[day] = {
        messages: 0,
        tokens: 0,
        codex: emptySourceStats(),
        claude: emptySourceStats()
    };
}

function addMessage(day, source) {
    if (targetDaySet.has(day)) {
        stats[day].messages += 1;
        if (source && stats[day][source]) {
            stats[day][source].messages += 1;
        }
    }
}

function addTokens(day, tokens, source) {
    if (targetDaySet.has(day)) {
        stats[day].tokens += tokens;
        if (source && stats[day][source]) {
            stats[day][source].tokens += tokens;
        }
    }
}

function codexSessionPaths() {
    const codexHome = pathJoin(home, '.codex');
    const paths = new Set();
    for (const day of targetDays) {
        const parts = day.split('-');
        for (const path of jsonlFilesInDirectory(pathJoin(codexHome, 'sessions', parts[0], parts[1], parts[2]))) {
            paths.add(path);
        }
        for (const path of jsonlFilesInDirectory(pathJoin(codexHome, 'archived_sessions'))) {
            if (path.split('/').pop().startsWith(`rollout-${day}`)) {
                paths.add(path);
            }
        }
    }
    for (const path of envValue('AGENT_MESSAGE_STATS_CODEX_STATE_ROLLOUT_PATHS').split(/\n/)) {
        const trimmed = path.trim();
        if (trimmed !== '' && fileExists(trimmed)) {
            paths.add(trimmed);
        }
    }
    return Array.from(paths).sort();
}

const parsedCodexFiles = {};
const codexSessionPathByID = {};
let didIndexAllCodexSessions = false;

function stringValue(value) {
    if (typeof value === 'string') {
        return value;
    }
    if (typeof value === 'number') {
        return String(value);
    }
    return null;
}

function codexForkParentID(payload) {
    if (!payload) {
        return null;
    }
    for (const key of ['forked_from_id', 'forkedFromId', 'parent_session_id', 'parentSessionId']) {
        const value = stringValue(payload[key]);
        if (value && value.trim() !== '') {
            return value.trim();
        }
    }
    return null;
}

function rememberCodexSessionPath(path, sessionID) {
    if (sessionID) {
        codexSessionPathByID[sessionID] = path;
    }
}

function parsedCodexFile(path) {
    if (parsedCodexFiles[path]) {
        return parsedCodexFiles[path];
    }

    const parsed = {
        metadata: { sessionID: null, forkedFromID: null, forkTimestamp: null },
        messages: [],
        tokenEvents: []
    };

    readJSONLines(path, row => {
        if (row.type === 'session_meta') {
            const payload = row.payload || {};
            parsed.metadata = {
                sessionID: stringValue(payload.session_id) ||
                    stringValue(payload.sessionId) ||
                    stringValue(payload.id) ||
                    stringValue(row.session_id) ||
                    stringValue(row.sessionId) ||
                    stringValue(row.id),
                forkedFromID: codexForkParentID(payload),
                forkTimestamp: stringValue(payload.timestamp) || stringValue(row.timestamp)
            };
        }

        if (row.type !== 'event_msg' || !row.payload || typeof row.timestamp !== 'string') {
            return;
        }

        const payload = row.payload;
        const date = parseISODate(row.timestamp);
        const day = date ? dayString(date) : null;

        if (payload.type === 'user_message' &&
            typeof payload.message === 'string' &&
            payload.message.trim() !== '') {
            parsed.messages.push({
                timestamp: row.timestamp,
                date,
                day,
                clientID: typeof payload.client_id === 'string' ? payload.client_id : null,
                fingerprint: fingerprint(payload.message)
            });
        }

        if (payload.type === 'token_count' && payload.info) {
            parsed.tokenEvents.push({
                timestamp: row.timestamp,
                date,
                day,
                total: payload.info.total_token_usage ? tokenUsage(payload.info.total_token_usage) : null,
                last: payload.info.last_token_usage ? tokenUsage(payload.info.last_token_usage) : null
            });
        }
    });

    parsedCodexFiles[path] = parsed;
    rememberCodexSessionPath(path, parsed.metadata.sessionID);
    return parsed;
}

function indexAllCodexSessions() {
    if (didIndexAllCodexSessions) {
        return;
    }
    didIndexAllCodexSessions = true;
    const codexHome = pathJoin(home, '.codex');
    for (const root of [
        pathJoin(codexHome, 'sessions'),
        pathJoin(codexHome, 'archived_sessions')
    ]) {
        for (const path of recursiveJSONLFiles(root)) {
            const metadata = parsedCodexFile(path).metadata;
            rememberCodexSessionPath(path, metadata.sessionID);
        }
    }
}

function codexSessionPath(sessionID) {
    if (!sessionID) {
        return null;
    }
    if (codexSessionPathByID[sessionID]) {
        return codexSessionPathByID[sessionID];
    }
    indexAllCodexSessions();
    return codexSessionPathByID[sessionID] || null;
}

function consumeFingerprint(fingerprintValue, counts) {
    const count = counts[fingerprintValue] || 0;
    if (count <= 0) {
        return false;
    }
    if (count === 1) {
        delete counts[fingerprintValue];
    } else {
        counts[fingerprintValue] = count - 1;
    }
    return true;
}

function cloneCounts(counts) {
    const cloned = {};
    for (const key of Object.keys(counts)) {
        cloned[key] = counts[key];
    }
    return cloned;
}

function codexTokenSnapshots(path) {
    const snapshots = [];
    let runningTotal = null;
    for (const event of parsedCodexFile(path).tokenEvents) {
        if (event.total) {
            runningTotal = event.total;
        } else if (event.last) {
            runningTotal = addUsage(runningTotal || zeroUsage(), event.last);
        }
        if (runningTotal) {
            snapshots.push({
                timestamp: event.timestamp,
                date: event.date,
                day: event.day,
                tokens: runningTotal
            });
        }
    }
    return snapshots;
}

function collectCodex() {
    const records = [];
    const codexHome = pathJoin(home, '.codex');

    readJSONLines(pathJoin(codexHome, 'history.jsonl'), row => {
        if (typeof row.ts !== 'number' || typeof row.text !== 'string' || row.text.trim() === '') {
            return;
        }
        const date = new Date(row.ts * 1000);
        const day = dayString(date);
        if (!targetDaySet.has(day)) {
            return;
        }
        records.push({
            timestamp: date.getTime(),
            fingerprint: fingerprint(row.text)
        });
    });

    const paths = codexSessionPaths();
    for (const path of paths) {
        parsedCodexFile(path);
    }

    const seenClientIDs = new Set();
    const parentMessageCounts = {};

    function inheritedMessageCounts(parentSessionID, forkedAt) {
        if (!forkedAt) {
            return null;
        }
        if (parentMessageCounts[parentSessionID]) {
            return cloneCounts(parentMessageCounts[parentSessionID]);
        }
        const parentPath = codexSessionPath(parentSessionID);
        if (!parentPath) {
            return null;
        }
        const cutoffDate = parseISODate(forkedAt);
        const counts = {};
        for (const message of parsedCodexFile(parentPath).messages) {
            const isAtOrBefore = message.date && cutoffDate
                ? message.date.getTime() <= cutoffDate.getTime()
                : message.timestamp <= forkedAt;
            if (!isAtOrBefore) {
                continue;
            }
            counts[message.fingerprint] = (counts[message.fingerprint] || 0) + 1;
        }
        parentMessageCounts[parentSessionID] = counts;
        return cloneCounts(counts);
    }

    for (const path of paths) {
        const parsed = parsedCodexFile(path);
        const metadata = parsed.metadata;
        rememberCodexSessionPath(path, metadata.sessionID);
        const forkTimestamp = metadata.forkTimestamp || '';
        const forkDate = parseISODate(forkTimestamp);
        let inheritedCounts = metadata.forkedFromID
            ? inheritedMessageCounts(metadata.forkedFromID, forkTimestamp)
            : null;

        for (const message of parsed.messages) {
            if (!message.clientID || seenClientIDs.has(message.clientID) || !message.date) {
                continue;
            }
            seenClientIDs.add(message.clientID);

            if (inheritedCounts) {
                const isAtOrBeforeFork = forkDate
                    ? message.date.getTime() <= forkDate.getTime()
                    : forkTimestamp !== '' && message.timestamp <= forkTimestamp;

                if (isAtOrBeforeFork) {
                    consumeFingerprint(message.fingerprint, inheritedCounts);
                    if (Object.keys(inheritedCounts).length === 0) {
                        inheritedCounts = null;
                    }
                    continue;
                }

                if (consumeFingerprint(message.fingerprint, inheritedCounts)) {
                    if (Object.keys(inheritedCounts).length === 0) {
                        inheritedCounts = null;
                    }
                    continue;
                }

                inheritedCounts = null;
            }

            const day = message.day || dayString(message.date);
            if (!targetDaySet.has(day)) {
                continue;
            }
            records.push({
                timestamp: message.date.getTime(),
                fingerprint: message.fingerprint
            });
        }
    }

    const unique = new Set();
    for (const record of records) {
        const key = `${Math.round(record.timestamp / 1000)}|${record.fingerprint}`;
        if (unique.has(key)) {
            continue;
        }
        unique.add(key);
        addMessage(dayString(new Date(record.timestamp)), 'codex');
    }

    const parentSnapshots = {};

    function resolveForkBaseline(parentSessionID, forkedAt) {
        if (!forkedAt) {
            return { resolved: false, baseline: null };
        }
        let snapshots = parentSnapshots[parentSessionID];
        if (!snapshots) {
            const parentPath = codexSessionPath(parentSessionID);
            if (!parentPath) {
                return { resolved: false, baseline: null };
            }
            snapshots = codexTokenSnapshots(parentPath);
            parentSnapshots[parentSessionID] = snapshots;
        }

        const cutoffDate = parseISODate(forkedAt);
        let inherited = null;
        for (const snapshot of snapshots) {
            const isAtOrBefore = snapshot.date && cutoffDate
                ? snapshot.date.getTime() <= cutoffDate.getTime()
                : snapshot.timestamp <= forkedAt;
            if (isAtOrBefore) {
                inherited = snapshot.tokens;
            }
        }
        return { resolved: true, baseline: inherited };
    }

    for (const path of paths) {
        const parsed = parsedCodexFile(path);
        const metadata = parsed.metadata;
        rememberCodexSessionPath(path, metadata.sessionID);

        let previousTotal = null;
        let inheritedTotals = null;
        let remainingInheritedTotals = null;
        let hasUnresolvedForkBaseline = false;
        let unresolvedForkTotalWatermark = null;
        let rawTotalsBaseline = null;
        let sawDivergentTotals = false;

        if (metadata.forkedFromID) {
            const baseline = resolveForkBaseline(metadata.forkedFromID, metadata.forkTimestamp || '');
            if (baseline.resolved) {
                inheritedTotals = baseline.baseline;
                remainingInheritedTotals = baseline.baseline;
            } else {
                hasUnresolvedForkBaseline = true;
            }
        }

        function adjustedLastDelta(rawDelta) {
            if (!remainingInheritedTotals) {
                return rawDelta;
            }
            const adjusted = {
                input: Math.max(0, rawDelta.input - remainingInheritedTotals.input),
                cacheRead: Math.max(0, rawDelta.cacheRead - remainingInheritedTotals.cacheRead),
                cacheCreation: 0,
                output: Math.max(0, rawDelta.output - remainingInheritedTotals.output)
            };
            const nextRemaining = {
                input: Math.max(0, remainingInheritedTotals.input - rawDelta.input),
                cacheRead: Math.max(0, remainingInheritedTotals.cacheRead - rawDelta.cacheRead),
                cacheCreation: 0,
                output: Math.max(0, remainingInheritedTotals.output - rawDelta.output)
            };
            remainingInheritedTotals = usageTotal(nextRemaining) === 0 ? null : nextRemaining;
            return adjusted;
        }

        for (const event of parsed.tokenEvents) {
            if (!event.date) {
                continue;
            }
            const total = event.total;
            const last = event.last;
            let delta = null;

            const handledUnresolvedForkTotal = hasUnresolvedForkBaseline && total !== null;
            if (hasUnresolvedForkBaseline && total) {
                if (last && unresolvedForkTotalWatermark) {
                    const rawTotalDelta = codexTotalDelta(unresolvedForkTotalWatermark, total);
                    const adjustedDelta = codexMinTotals(last, rawTotalDelta);
                    delta = adjustedDelta;
                    previousTotal = addUsage(previousTotal || zeroUsage(), adjustedDelta);
                    rawTotalsBaseline = previousTotal;
                }
                unresolvedForkTotalWatermark = total;
            }

            if (!handledUnresolvedForkTotal && total && metadata.forkedFromID && !hasUnresolvedForkBaseline) {
                const currentTotal = codexAdjustedTotal(total, inheritedTotals);
                const adjustedDelta = sawDivergentTotals
                    ? codexDivergentTotalDelta(rawTotalsBaseline, previousTotal, currentTotal)
                    : codexTotalDelta(rawTotalsBaseline, currentTotal);
                delta = adjustedDelta;
                previousTotal = addUsage(previousTotal || zeroUsage(), adjustedDelta);
                rawTotalsBaseline = currentTotal;
                if (!codexTotalsEqual(rawTotalsBaseline, previousTotal)) {
                    sawDivergentTotals = true;
                }
                remainingInheritedTotals = null;
            } else if (!handledUnresolvedForkTotal && last) {
                const hadRemainingInheritedTotals = remainingInheritedTotals !== null;
                let adjustedDelta = adjustedLastDelta(last);

                if (total && !hasUnresolvedForkBaseline) {
                    const currentTotal = codexAdjustedTotal(total, inheritedTotals);
                    const totalDelta = codexTotalDelta(rawTotalsBaseline, currentTotal);
                    if (!hadRemainingInheritedTotals &&
                        codexShouldPreferTotalDelta(rawTotalsBaseline, currentTotal, totalDelta, last, sawDivergentTotals)) {
                        adjustedDelta = totalDelta;
                        remainingInheritedTotals = null;
                    }
                    const countedTotal = addUsage(previousTotal || zeroUsage(), adjustedDelta);
                    previousTotal = countedTotal;
                    rawTotalsBaseline = currentTotal;
                    if (!codexTotalsEqual(currentTotal, countedTotal)) {
                        sawDivergentTotals = true;
                    }
                } else {
                    const countedTotal = addUsage(previousTotal || zeroUsage(), adjustedDelta);
                    previousTotal = countedTotal;
                    rawTotalsBaseline = countedTotal;
                }
                delta = adjustedDelta;
            } else if (!handledUnresolvedForkTotal && total) {
                const currentTotal = codexAdjustedTotal(total, inheritedTotals);
                const adjustedDelta = sawDivergentTotals
                    ? codexDivergentTotalDelta(rawTotalsBaseline, previousTotal, currentTotal)
                    : codexTotalDelta(rawTotalsBaseline, currentTotal);
                delta = adjustedDelta;
                previousTotal = addUsage(previousTotal || zeroUsage(), adjustedDelta);
                rawTotalsBaseline = currentTotal;
                if (!codexTotalsEqual(rawTotalsBaseline, previousTotal)) {
                    sawDivergentTotals = true;
                }
                remainingInheritedTotals = null;
            }

            if (!delta || usageTotal(delta) <= 0) {
                continue;
            }
            const day = event.day || dayString(event.date);
            if (!targetDaySet.has(day)) {
                continue;
            }
            const clamped = {
                input: delta.input,
                cacheRead: Math.min(delta.cacheRead, delta.input),
                cacheCreation: 0,
                output: delta.output
            };
            addTokens(day, codexTokenTotal(clamped), 'codex');
        }
    }
}

function collectClaudeMessages() {
    const records = [];
    const claudeHome = pathJoin(home, '.claude');

    readJSONLines(pathJoin(claudeHome, 'history.jsonl'), row => {
        if (typeof row.timestamp !== 'number' || typeof row.display !== 'string' || row.display.trim() === '') {
            return;
        }
        const date = new Date(row.timestamp);
        const day = dayString(date);
        if (!targetDaySet.has(day)) {
            return;
        }
        records.push({
            source: 'history',
            sessionID: typeof row.sessionId === 'string' ? row.sessionId : '',
            timestamp: date.getTime(),
            fingerprint: fingerprint(row.display)
        });
    });

    const projects = pathJoin(claudeHome, 'projects');
    for (const path of recursiveJSONLFiles(projects)) {
        readJSONLines(path, row => {
            if (row.type !== 'user' || row.isMeta === true || row.isSidechain === true || !row.message) {
                return;
            }
            if (row.message.role !== 'user' || typeof row.timestamp !== 'string') {
                return;
            }
            const date = parseISODate(row.timestamp);
            if (!date) {
                return;
            }
            const day = dayString(date);
            if (!targetDaySet.has(day)) {
                return;
            }
            const text = manualClaudeText(messageContentText(row.message.content));
            if (text === '') {
                return;
            }
            records.push({
                source: 'project',
                sessionID: typeof row.sessionId === 'string' ? row.sessionId : '',
                timestamp: date.getTime(),
                fingerprint: fingerprint(text)
            });
        });
    }

    records.sort((lhs, rhs) => {
        const left = `${lhs.sessionID}|${lhs.fingerprint}|${lhs.timestamp}`;
        const right = `${rhs.sessionID}|${rhs.fingerprint}|${rhs.timestamp}`;
        return left < right ? -1 : (left > right ? 1 : 0);
    });

    const unique = [];
    const lastByKey = {};
    for (const record of records) {
        const key = `${record.sessionID}|${record.fingerprint}`;
        const previous = lastByKey[key];
        if (previous && Math.abs((record.timestamp - previous.timestamp) / 1000) <= 60) {
            if (previous.source === 'history' && record.source === 'project') {
                const index = unique.findIndex(item =>
                    item.sessionID === previous.sessionID &&
                    item.timestamp === previous.timestamp &&
                    item.fingerprint === previous.fingerprint
                );
                if (index >= 0) {
                    unique[index] = record;
                }
                lastByKey[key] = record;
            }
            continue;
        }
        unique.push(record);
        lastByKey[key] = record;
    }

    for (const record of unique) {
        addMessage(dayString(new Date(record.timestamp)), 'claude');
    }
}

function collectClaudeTokens() {
    for (const root of [
        pathJoin(home, '.config', 'claude', 'projects'),
        pathJoin(home, '.claude', 'projects')
    ]) {
        for (const path of recursiveJSONLFiles(root)) {
            const keyedRows = {};
            const unkeyedRows = [];
            readJSONLines(path, row => {
                if (row.type !== 'assistant' || typeof row.timestamp !== 'string' || !row.message || !row.message.usage) {
                    return;
                }
                const date = parseISODate(row.timestamp);
                if (!date) {
                    return;
                }
                const day = dayString(date);
                if (!targetDaySet.has(day)) {
                    return;
                }
                const usage = tokenUsage(row.message.usage);
                if (claudeTokenTotal(usage) <= 0) {
                    return;
                }
                if (typeof row.message.id === 'string' && typeof row.requestId === 'string') {
                    keyedRows[`${row.message.id}:${row.requestId}`] = { day, usage };
                } else {
                    unkeyedRows.push({ day, usage });
                }
            });

            for (const key of Object.keys(keyedRows)) {
                const row = keyedRows[key];
                addTokens(row.day, claudeTokenTotal(row.usage), 'claude');
            }
            for (const row of unkeyedRows) {
                addTokens(row.day, claudeTokenTotal(row.usage), 'claude');
            }
        }
    }
}

collectCodex();
collectClaudeMessages();
collectClaudeTokens();

const today = targetDays[targetDays.length - 1];
const sevenDayMessages = targetDays.reduce((sum, day) => sum + stats[day].messages, 0);
const sevenDayTokens = targetDays.reduce((sum, day) => sum + stats[day].tokens, 0);
const sevenDayCodex = targetDays.reduce((sum, day) => ({
    messages: sum.messages + stats[day].codex.messages,
    tokens: sum.tokens + stats[day].codex.tokens
}), emptySourceStats());
const sevenDayClaude = targetDays.reduce((sum, day) => ({
    messages: sum.messages + stats[day].claude.messages,
    tokens: sum.tokens + stats[day].claude.tokens
}), emptySourceStats());

const lines = [];
lines.push('🌟 今日数据：');
lines.push(`今日总发消息条数: ${stats[today].messages}`);
lines.push(`今日消费 token 数: ${formatTokenCount(stats[today].tokens)}`);
lines.push('');
lines.push(formatTableRow(['来源', '条数', '消耗 token'], [12, 10]));
lines.push(formatTableRow(['Codex', stats[today].codex.messages, formatTokenCount(stats[today].codex.tokens)], [12, 10]));
lines.push(formatTableRow(['Claude Code', stats[today].claude.messages, formatTokenCount(stats[today].claude.tokens)], [12, 10]));
lines.push('');
lines.push('🌟 近 7 日数据：');
lines.push('总数：');
lines.push(`近 7 日总发消息条数: ${sevenDayMessages}`);
lines.push(`近 7 日总消耗 token: ${formatTokenCount(sevenDayTokens)}`);
lines.push('');
lines.push(formatTableRow(['来源', '条数', '消耗 token'], [12, 10]));
lines.push(formatTableRow(['Codex', sevenDayCodex.messages, formatTokenCount(sevenDayCodex.tokens)], [12, 10]));
lines.push(formatTableRow(['Claude Code', sevenDayClaude.messages, formatTokenCount(sevenDayClaude.tokens)], [12, 10]));
lines.push('');
lines.push('明细：');
lines.push(formatTableRow(['日期', '总条数', '总消耗 token', 'Codex', 'Claude Code'], [10, 10, 14, 16]));
for (const day of targetDays.slice().reverse()) {
    lines.push(formatTableRow([
        day,
        stats[day].messages,
        formatTokenCount(stats[day].tokens),
        sourceSummary(stats[day].codex),
        sourceSummary(stats[day].claude)
    ], [10, 10, 14, 16]));
}
lines.join('\n');
JXA
