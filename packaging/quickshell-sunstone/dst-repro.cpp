// SystemClock::schedule's next-tick math, old and patched, at a given "now".
#include <QDateTime>
#include <QTimeZone>
#include <cstdio>
enum P { Hours = 1, Minutes = 2, Seconds = 3 };
static QDateTime oldNext(QDateTime cur, int prec) {
	auto t = cur.time(); auto n = cur;
	n.setTime(QTime(prec >= Hours ? t.hour() : 0, prec >= Minutes ? t.minute() : 0, prec >= Seconds ? t.second() : 0));
	if (prec >= Seconds) n = n.addSecs(1); else if (prec >= Minutes) n = n.addSecs(60); else n = n.addSecs(3600);
	return n;
}
static QDateTime newNext(QDateTime cur, int prec) {
	qint64 unit = prec >= Seconds ? 1 : prec >= Minutes ? 60 : 3600;
	auto offset = cur.offsetFromUtc();
	auto local = cur.toSecsSinceEpoch() + offset;
	return QDateTime::fromSecsSinceEpoch((local / unit + 1) * unit - offset, cur.timeZone());
}
int main() {
	auto tz = QTimeZone("America/Chicago");
	int bad = 0;
	// Every 7 s across both fall-back and spring-forward nights, both precisions.
	for (auto [startUtc, hours] : {std::pair{QDateTime(QDate(2026, 11, 1), QTime(4, 0), QTimeZone::UTC), 4},
	                              std::pair{QDateTime(QDate(2027, 3, 14), QTime(5, 0), QTimeZone::UTC), 4}}) {
		for (qint64 s = 0; s < hours * 3600; s += 7) {
			auto cur = startUtc.addSecs(s).toTimeZone(tz).addMSecs(250);
			for (int prec : {Minutes, Seconds}) {
				auto o = cur.msecsTo(oldNext(cur, prec)), n = cur.msecsTo(newNext(cur, prec));
				qint64 max = prec == Seconds ? 1000 : 60000;
				if (n <= 0 || n > max) { bad++; printf("NEW BAD %s prec=%d delay=%lld\n", qPrintable(cur.toString(Qt::ISODateWithMs)), prec, n); }
				static int shown = 0;
				if (o <= 0 && shown++ < 2) printf("old negative: now %s prec=%d delay=%lld ms\n", qPrintable(cur.toString(Qt::ISODateWithMs)), prec, o);
			}
		}
	}
	// A tick lands on the boundary the wall clock shows.
	auto at = QDateTime(QDate(2026, 11, 1), QTime(6, 30, 20), QTimeZone::UTC).toTimeZone(tz);
	printf("2nd 01:30:20 local -> next minute %s\n", qPrintable(newNext(at, Minutes).toString(Qt::ISODate)));
	auto edge = QDateTime(QDate(2026, 11, 1), QTime(5, 59, 30), QTimeZone::UTC).toTimeZone(tz);
	printf("01:59:30 local -> next minute %s\n", qPrintable(newNext(edge, Minutes).toString(Qt::ISODate)));
	printf("patched bad delays: %d\n", bad);
	return bad != 0;
}
