"""Verify a folder backup file by file before the source drive is erased.

Walks every file under the source folder, finds the same relative path under
the backup folder, and compares their SHA-256 hashes. Prints a summary and
writes every mismatch or missing file to a report. Exits with code 0 only if
every single source file has an identical copy in the backup, so a script can
refuse to erase the source unless this passes.

Usage:  python -I step2_verify_backup.py <source folder> <backup folder> <report file>
"""
import hashlib
import os
import sys
import time


def hash_file(file_path):
    """Return the SHA-256 hex digest of one file, read in 4 MiB pieces so a
    large video never has to fit in memory at once."""
    hasher = hashlib.sha256()
    with open(file_path, "rb") as file_handle:
        for piece in iter(lambda: file_handle.read(4 * 1024 * 1024), b""):
            hasher.update(piece)
    return hasher.hexdigest()


def main():
    """Compare every source file with its backup copy and report the result."""
    source_root, backup_root, report_path = sys.argv[1], sys.argv[2], sys.argv[3]
    # Folders Windows and macOS create for their own bookkeeping; they are
    # often unreadable and hold nothing of the owner's.
    skipped_folder_names = {"System Volume Information", "$RECYCLE.BIN"}
    started = time.time()
    checked_count = 0
    checked_bytes = 0
    problems = []
    # os.walk silently skips a folder it cannot open, which would let its
    # files go unchecked yet still pass. Record every such folder as a
    # problem instead, so an unreadable folder always fails the check.
    def record_unreadable_folder(error):
        problems.append(f"UNREADABLE FOLDER  {getattr(error, 'filename', '?')}  ({error})")

    for folder_path, folder_names, file_names in os.walk(source_root, onerror=record_unreadable_folder):
        folder_names[:] = [name for name in folder_names if name not in skipped_folder_names]
        for file_name in file_names:
            source_path = os.path.join(folder_path, file_name)
            relative_path = os.path.relpath(source_path, source_root)
            backup_path = os.path.join(backup_root, relative_path)
            try:
                if not os.path.isfile(backup_path):
                    problems.append(f"MISSING  {relative_path}")
                    continue
                if hash_file(source_path) != hash_file(backup_path):
                    problems.append(f"DIFFERS  {relative_path}")
                    continue
            except OSError as error:
                problems.append(f"UNREADABLE  {relative_path}  ({error})")
                continue
            checked_count += 1
            checked_bytes += os.path.getsize(source_path)
    with open(report_path, "w", encoding="utf-8") as report:
        report.write(f"source {source_root}\nbackup {backup_root}\n")
        report.write(f"identical files {checked_count}, {checked_bytes / 1e9:.2f} GB\n")
        report.write(f"problems {len(problems)}\n")
        report.writelines(line + "\n" for line in problems)
    print(f"identical files: {checked_count} ({checked_bytes / 1e9:.2f} GB) in {time.time() - started:.0f} s")
    print(f"problems: {len(problems)}")
    for line in problems[:20]:
        print("  " + line)
    sys.exit(0 if not problems else 1)


if __name__ == "__main__":
    main()
