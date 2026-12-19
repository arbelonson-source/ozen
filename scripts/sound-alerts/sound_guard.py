import argparse
import csv
import datetime
import sys
from pathlib import Path

PHONES = ("android", "iphone")
MONOXIDE_SUFFIX = "-co"


def rows(path):
    with open(path, newline="") as handle:
        return list(csv.DictReader((line for line in handle if not line.startswith("#")), delimiter="\t", quoting=csv.QUOTE_NONE))


def is_monoxide(column):
    return column.endswith(MONOXIDE_SUFFIX)


def is_alarm(column, kind):
    if is_monoxide(column):
        return kind.startswith("monoxide") and kind != "monoxide-control"
    return kind.startswith("alarm")


def current(index, phones, results):
    files = [rows(path) for path in results]
    has = ["co_alerted" in (file[0] if file else {}) for file in files]
    if any(has) and not all(has):
        sys.exit("some result files have a co_alerted column and some do not")
    columns = list(phones) + ([phone + MONOXIDE_SUFFIX for phone in phones] if all(has) else [])
    heard = {}
    for phone, file in zip(phones, files):
        heard[phone] = {r["name"]: int(r["alerted"]) for r in file}
        if all(has):
            heard[phone + MONOXIDE_SUFFIX] = {r["name"]: int(r["co_alerted"]) for r in file}
    listed = rows(index)
    missing = ["no %s result for %s" % (column, r["name"]) for r in listed for column in columns if r["name"] not in heard[column]]
    if missing:
        sys.exit("\n".join(missing))
    table = {}
    for row in listed:
        name = row["name"]
        table[name] = dict({"kind": row["kind"]}, **{column: heard[column][name] for column in columns})
    return table, columns


def summary(table, phones):
    for phone in phones:
        if is_monoxide(phone):
            real = [value[phone] for value in table.values() if is_alarm(phone, value["kind"])]
            other = [value[phone] for value in table.values() if not is_alarm(phone, value["kind"])]
            print("%s: carbon monoxide alarm tests alerted: %d of %d" % (phone, sum(real), len(real)))
            print("%s: other tests falsely alerted: %d of %d" % (phone, sum(other), len(other)))
            continue
        for title, prefix in (("real alarm tests alerted", "alarm"), ("non-alarm tests falsely alerted", "other")):
            hits = [value[phone] for value in table.values() if value["kind"].startswith(prefix)]
            print("%s: %s: %d of %d" % (phone, title, sum(hits), len(hits)))
        monoxide = [value[phone] for value in table.values() if value["kind"].startswith("monoxide")]
        if monoxide:
            print("%s: smoke alerts on carbon monoxide clips and controls: %d of %d" % (phone, sum(monoxide), len(monoxide)))


def write(table, phones, path, reason):
    notes = [line for line in path.read_text().splitlines() if line.startswith("#")] if path.exists() else []
    notes.append("# %s: %s" % (datetime.date.today().isoformat(), " ".join(reason.split())))
    body = ["name\tkind\t" + "\t".join(phones)]
    for name in sorted(table):
        body.append("\t".join([name, table[name]["kind"]] + [str(table[name][phone]) for phone in phones]))
    path.write_text("\n".join(notes + body) + "\n")


def compare(table, phones, path, exact):
    baseline = {r["name"]: r for r in rows(path)}
    known = set(next(iter(baseline.values()), {}))
    stale = [phone for phone in phones if phone not in known]
    if stale:
        sys.exit("the baseline has no %s column: write it again with this run's results" % ", ".join(stale))
    extra = [column for column in known if is_monoxide(column) and column not in phones]
    if extra:
        sys.exit("the results have no co_alerted column but the baseline has %s: the replay is too old" % ", ".join(sorted(extra)))
    failed = []
    for name in sorted(set(baseline) - set(table)):
        failed.append("GONE from the clip set: " + name)
    for name in sorted(set(table) - set(baseline)):
        failed.append("NOT IN the baseline: " + name)
    better = []
    for name in sorted(set(table) & set(baseline)):
        if baseline[name]["kind"] != table[name]["kind"]:
            failed.append("CHANGED KIND: " + name)
            continue
        for phone in phones:
            alarm = is_alarm(phone, table[name]["kind"])
            was, now = int(baseline[name][phone]), table[name][phone]
            if was == now:
                continue
            if bool(now) == alarm and exact:
                failed.append("%s %s: %s" % ("NOW HEARD" if alarm else "NO LONGER FALSE", phone, name))
            elif bool(now) == alarm:
                better.append("better %s: %s" % (phone, name))
            else:
                failed.append("%s %s: %s" % ("NOW MISSED" if alarm else "NEW FALSE ALERT", phone, name))
    for line in better + failed:
        print(line)
    change = "different from" if exact else "worse than"
    print("FAIL: %d %s the baseline" % (len(failed), change) if failed else "PASS: nothing %s the baseline" % change)
    return 1 if failed else 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=("compare", "write"))
    parser.add_argument("index", type=Path)
    parser.add_argument("results", type=Path, nargs="+")
    parser.add_argument("baseline", type=Path)
    parser.add_argument("--reason")
    parser.add_argument("--column", action="append", help="name of each result file, default android and iphone")
    parser.add_argument("--exact", action="store_true", help="fail on any change, a better result too")
    args = parser.parse_args()
    phones = args.column or PHONES
    if len(phones) != len(args.results):
        parser.error("%d result files for %d columns" % (len(args.results), len(phones)))
    table, columns = current(args.index, phones, args.results)
    summary(table, columns)
    if args.command == "compare":
        return compare(table, columns, args.baseline, args.exact)
    if not args.reason or not args.reason.strip():
        parser.error("write needs --reason \"why the baseline changes\"")
    write(table, columns, args.baseline, args.reason)
    return 0


sys.exit(main())
