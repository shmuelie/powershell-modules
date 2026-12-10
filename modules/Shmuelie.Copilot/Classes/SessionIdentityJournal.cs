using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;

namespace Shmuelie.Copilot
{
    public sealed class LifecycleJournalRecord
    {
        public string Json { get; set; }
        public bool Incomplete { get; set; }
    }

    public sealed class SessionIdentityJournal : IDisposable
    {
        private readonly IEnumerator<LifecycleJournalRecord> records;

        private SessionIdentityJournal(string path) { records = ReadRecords(path).GetEnumerator(); }
        public static SessionIdentityJournal Read(string path) { return new SessionIdentityJournal(path); }
        public LifecycleJournalRecord Current { get { return records.Current; } }
        public bool MoveNext() { return records.MoveNext(); }
        public void Dispose() { records.Dispose(); }

        private static IEnumerable<LifecycleJournalRecord> ReadRecords(string path)
        {
            long length = new FileInfo(path).Length;
            using var stream = new SnapshotStream(path, length);

            var bom = new byte[3];
            int bomRead = ReadExactUpTo(stream, bom, 0, 3);
            if (bomRead >= 2 && bom[0] == 0xFF && bom[1] == 0xFE)
            {
                stream.Seek(2, SeekOrigin.Begin);
                foreach (var record in ReadUtf16Records(stream, bigEndian: false))
                    yield return record;
                yield break;
            }
            if (bomRead >= 2 && bom[0] == 0xFE && bom[1] == 0xFF)
            {
                stream.Seek(2, SeekOrigin.Begin);
                foreach (var record in ReadUtf16Records(stream, bigEndian: true))
                    yield return record;
                yield break;
            }

            long startOffset = (bomRead == 3 && bom[0] == 0xEF && bom[1] == 0xBB && bom[2] == 0xBF) ? 3 : 0;
            stream.Seek(startOffset, SeekOrigin.Begin);

            foreach (var record in ReadUtf8Records(stream, startOffset))
                yield return record;
        }

        private static IEnumerable<LifecycleJournalRecord> ReadUtf8Records(SnapshotStream stream, long initialOffset)
        {
            const int BufferSize = 65536;
            var buffer = new byte[BufferSize];
            int bufPos = 0;
            int bufLen = 0;
            long bufFileOffset = initialOffset;
            long position = initialOffset;
            var token = new byte[512];

            while (true)
            {
                long lineStart = position;
                int depth = 0;
                bool quoted = false, escaped = false, expectType = false, foundType = false;
                string pending = null, type = null;
                int tokenLen = 0;
                bool tokenOverflow = false;
                bool eof = false;

                while (true)
                {
                    if (bufPos >= bufLen)
                    {
                        bufFileOffset = position;
                        bufLen = stream.Read(buffer, 0, buffer.Length);
                        bufPos = 0;
                        if (bufLen == 0)
                        {
                            eof = true;
                            break;
                        }
                    }

                    byte b = buffer[bufPos++];
                    position++;
                    if (b == (byte)'\n' || b == (byte)'\r')
                        break;

                    if (quoted)
                    {
                        if (!escaped && b == (byte)'"')
                        {
                            quoted = false;
                            if (depth == 1)
                                pending = tokenOverflow ? null : Encoding.UTF8.GetString(token, 0, tokenLen);
                        }
                        else
                        {
                            if (depth == 1 && !tokenOverflow)
                            {
                                if (tokenLen < token.Length)
                                    token[tokenLen++] = b;
                                else
                                    tokenOverflow = true;
                            }
                            if (escaped)
                                escaped = false;
                            else if (b == (byte)'\\')
                                escaped = true;
                        }
                        continue;
                    }

                    if (b == (byte)' ' || b == (byte)'\t')
                        continue;

                    if (pending != null)
                    {
                        if (b == (byte)':')
                            expectType = !foundType && Decode(pending) == "type";
                        else if (expectType && !foundType)
                        {
                            type = Decode(pending);
                            foundType = true;
                            expectType = false;
                        }
                        pending = null;
                    }

                    if (b == (byte)'"')
                    {
                        quoted = true;
                        escaped = false;
                        tokenLen = 0;
                        tokenOverflow = false;
                    }
                    else if (b == (byte)'{' || b == (byte)'[')
                    {
                        if (expectType && depth == 1)
                            throw new FormatException("Event type must be a string.");
                        depth++;
                    }
                    else if (b == (byte)'}' || b == (byte)']')
                    {
                        depth--;
                    }
                }

                long lineEnd = eof ? position : position - 1;
                if (eof && lineStart == lineEnd)
                    yield break;

                if (pending != null && expectType && !foundType)
                    type = Decode(pending);

                if (eof && (quoted || depth > 0))
                {
                    yield return new LifecycleJournalRecord { Incomplete = true };
                    yield break;
                }

                bool lifecycle = type == "session.start" || type == "session.resume" ||
                    type == "session.context_changed";
                if (lifecycle)
                {
                    string json = ReadSliceAsString(stream, buffer, bufFileOffset, lineStart, lineEnd, Encoding.UTF8);
                    yield return new LifecycleJournalRecord { Json = json };
                }

                if (eof)
                    yield break;
            }
        }

        private static IEnumerable<LifecycleJournalRecord> ReadUtf16Records(SnapshotStream stream, bool bigEndian)
        {
            const int BufferSize = 65536;
            var buffer = new byte[BufferSize];
            int bufPos = 0;
            int bufLen = 0;
            long bufFileOffset = 2;
            long position = 2;
            Encoding encoding = bigEndian ? Encoding.BigEndianUnicode : Encoding.Unicode;
            var token = new StringBuilder(256);

            while (true)
            {
                long lineStart = position;
                int depth = 0;
                bool quoted = false, escaped = false, expectType = false, foundType = false;
                string pending = null, type = null;
                bool tokenOverflow = false;
                bool eof = false;

                while (true)
                {
                    if (bufPos + 1 >= bufLen)
                    {
                        int leftover = bufLen - bufPos;
                        if (leftover == 1)
                            buffer[0] = buffer[bufPos];
                        bufFileOffset = position - leftover;
                        int read = stream.Read(buffer, leftover, buffer.Length - leftover);
                        bufLen = leftover + read;
                        bufPos = 0;
                        if (bufLen < 2)
                        {
                            eof = true;
                            break;
                        }
                    }

                    char c = bigEndian
                        ? (char)((buffer[bufPos] << 8) | buffer[bufPos + 1])
                        : (char)(buffer[bufPos] | (buffer[bufPos + 1] << 8));
                    bufPos += 2;
                    position += 2;
                    if (c == '\n' || c == '\r')
                        break;

                    if (quoted)
                    {
                        if (!escaped && c == '"')
                        {
                            quoted = false;
                            if (depth == 1)
                                pending = tokenOverflow ? null : token.ToString();
                        }
                        else
                        {
                            if (depth == 1 && !tokenOverflow)
                            {
                                if (token.Length < 256)
                                    token.Append(c);
                                else
                                    tokenOverflow = true;
                            }
                            if (escaped)
                                escaped = false;
                            else if (c == '\\')
                                escaped = true;
                        }
                        continue;
                    }

                    if (char.IsWhiteSpace(c))
                        continue;

                    if (pending != null)
                    {
                        if (c == ':')
                            expectType = !foundType && Decode(pending) == "type";
                        else if (expectType && !foundType)
                        {
                            type = Decode(pending);
                            foundType = true;
                            expectType = false;
                        }
                        pending = null;
                    }

                    if (c == '"')
                    {
                        quoted = true;
                        escaped = false;
                        token.Clear();
                        tokenOverflow = false;
                    }
                    else if (c == '{' || c == '[')
                    {
                        if (expectType && depth == 1)
                            throw new FormatException("Event type must be a string.");
                        depth++;
                    }
                    else if (c == '}' || c == ']')
                    {
                        depth--;
                    }
                }

                long lineEnd = eof ? position : position - 2;
                if (eof && lineStart == lineEnd)
                    yield break;

                if (pending != null && expectType && !foundType)
                    type = Decode(pending);

                if (eof && (quoted || depth > 0))
                {
                    yield return new LifecycleJournalRecord { Incomplete = true };
                    yield break;
                }

                bool lifecycle = type == "session.start" || type == "session.resume" ||
                    type == "session.context_changed";
                if (lifecycle)
                {
                    string json = ReadSliceAsString(stream, buffer, bufFileOffset, lineStart, lineEnd, encoding);
                    yield return new LifecycleJournalRecord { Json = json };
                }

                if (eof)
                    yield break;
            }
        }

        private static string ReadSliceAsString(
            SnapshotStream stream,
            byte[] buffer,
            long bufFileOffset,
            long lineStart,
            long lineEnd,
            Encoding encoding)
        {
            long byteCount = lineEnd - lineStart;
            if (byteCount <= 0)
                return string.Empty;

            if (lineStart >= bufFileOffset)
            {
                int offsetInBuffer = (int)(lineStart - bufFileOffset);
                if (offsetInBuffer + byteCount <= buffer.Length)
                    return encoding.GetString(buffer, offsetInBuffer, (int)byteCount);
            }

            long savedPos = stream.Position;
            var slice = new byte[byteCount];
            stream.Seek(lineStart, SeekOrigin.Begin);
            int totalRead = 0;
            while (totalRead < slice.Length)
            {
                int read = stream.Read(slice, totalRead, slice.Length - totalRead);
                if (read == 0)
                    throw new EndOfStreamException("The identity recovery journal changed while being read.");
                totalRead += read;
            }
            stream.Seek(savedPos, SeekOrigin.Begin);
            return encoding.GetString(slice, 0, totalRead);
        }

        private static int ReadExactUpTo(Stream stream, byte[] buffer, int offset, int count)
        {
            int total = 0;
            while (total < count)
            {
                int read = stream.Read(buffer, offset + total, count - total);
                if (read == 0) break;
                total += read;
            }
            return total;
        }

        private sealed class SnapshotStream : FileStream
        {
            private readonly long length;

            public SnapshotStream(string path, long length)
                : base(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)
            {
                this.length = length;
            }

            public override int Read(byte[] buffer, int offset, int count)
            {
                return base.Read(buffer, offset, (int)Math.Min(count, Math.Max(0, length - Position)));
            }

            public override int Read(Span<byte> buffer)
            {
                return base.Read(buffer.Slice(0, (int)Math.Min(buffer.Length, Math.Max(0, length - Position))));
            }
        }

        private static string Decode(string text)
        {
            if (text.IndexOf('\\') < 0)
                return text;
            var decoded = new StringBuilder(text.Length);
            for (int i = 0; i < text.Length; i++)
            {
                char c = text[i];
                if (c != '\\')
                {
                    decoded.Append(c);
                    continue;
                }
                if (++i == text.Length)
                    throw new FormatException("Invalid JSON string escape.");
                switch (text[i])
                {
                    case '"': decoded.Append('"'); break;
                    case '\\': decoded.Append('\\'); break;
                    case '/': decoded.Append('/'); break;
                    case 'b': decoded.Append('\b'); break;
                    case 'f': decoded.Append('\f'); break;
                    case 'n': decoded.Append('\n'); break;
                    case 'r': decoded.Append('\r'); break;
                    case 't': decoded.Append('\t'); break;
                    case 'u':
                        if (i + 4 >= text.Length ||
                            !ushort.TryParse(text.Substring(i + 1, 4),
                                NumberStyles.HexNumber,
                                CultureInfo.InvariantCulture, out ushort value))
                            throw new FormatException("Invalid JSON Unicode escape.");
                        decoded.Append((char)value);
                        i += 4;
                        break;
                    default: throw new FormatException("Invalid JSON string escape.");
                }
            }
            return decoded.ToString();
        }
    }
}
