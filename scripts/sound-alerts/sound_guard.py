import argparse
import csv
import datetime
import sys
from pathlib import Path

PHONES = ("android", "iphone")


def rows(path):
    with open(path, newline="") as handle:
        return list(csv.DictReader((line for line in handle if not line.startswith("#")), delimiter="\t", quoting=csv.QUOTE_NONE))


def current(index, phones, results):
    heard = {phone: {r["name"]: int(r["alerted"]) for r in rows(path)} for phone, path in zip(phones, results)}
    listed = rows(index)
    missing = ["no %s result for %s" % (phone, r["name"]) for r in listed for phone in phones if r["name"] not in heard[phone]]
    if missing:
        sys.exit("\n".join(missing))
    table = {}
    for row in listed:
        name = row["name"]
        table[name] = dict({"kind": row["kind"]}, **{phone: heard[phone][name] for phone in phones})
    return table


def summary(table, phones):
    for phone in phones:
        for title, prefix in (("real alarm tests alerted", "alarm"), ("non-alarm tests falsely alerted", "other")):
            hits = [value[phone] for value in table.values() if value["kind"].startswith(prefix)]
            print("%s: %s: %d of %d" % (phone, title, sum(hits), len(hits)))


def write(table, phones, path, reason):
    notes = [line for line in path.read_text().splitlines() if line.startswith("#")] if path.exists() else []
    notes.append("# %s: %s" % (datetime.date.today().isoformat(), " ".join(reason.split())))
    body = ["name\tkind\t" + "\t".join(phones)]
    for name in sorted(table):
        body.append("\t".join([name, table[name]["kind"]] + [str(table[name][phone]) for phone in phones]))
    path.write_text("\n".join(notes + body) + "\n")


def compare(table, phones, path, exact):
    baseline = {r["name"]: r for r in rows(path)}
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
        alarm = table[name]["kind"].startswith("alarm")
        for phone in phones:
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
    table = current(args.index, phones, args.results)
    summary(table, phones)
    if args.command == "compare":
        return compare(table, phones, args.baseline, args.exact)
    if not args.reason or not args.reason.strip():
        parser.error("write needs --reason \"why the baseline changes\"")
    write(table, phones, args.baseline, args.reason)
    return 0


sys.exit(main())
