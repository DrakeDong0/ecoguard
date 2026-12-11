export const finite = value => typeof value === 'number' && Number.isFinite(value) && value >= 0;
export const integer = value => Number.isSafeInteger(value) && value >= 0;
export const textValue = value => typeof value === 'string' && value.trim().length > 0 && value.length <= 4096;
export const nullable = (value, predicate = finite) => value === null || predicate(value);
export const check = (condition, message) => { if (!condition) throw new Error(message); };
export const equal = isDeepStrictEqual;
export const timestamp = value => typeof value === 'string' && Number.isFinite(Date.parse(value));
// Swift emits UInt64 nanosecond clocks as JSON numbers. Long host uptime can
// exceed JS's exact-integer range. Use only ordering/coarse clock consistency,
// never these clocks to derive CPU or network metrics.
export const monotonic = value => finite(value) && Number.isInteger(value) && value <= 18446744073709551615;

export function bounded(value, minimum, maximum) {
  return integer(value) && value >= minimum && value <= maximum;
}

export function identityKey(identity) {
  check(identity && bounded(identity.pid, 2, 2147483647) && bounded(identity.userID, 0, 4294967295) &&
    integer(identity.startSeconds) && identity.startSeconds > 0 && bounded(identity.startMicroseconds, 0, 999999) &&
    textValue(identity.executablePath) && identity.executablePath.startsWith('/') && !identity.executablePath.includes('\0'),
  'Invalid native process identity.');
  return JSON.stringify(['pid', 'userID', 'startSeconds', 'startMicroseconds', 'executablePath'].map(key => identity[key]));
}
import { isDeepStrictEqual } from 'node:util';

