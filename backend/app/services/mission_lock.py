"""Serialize mission lifecycle and evaluation writes in a single server loop.

This is intentionally not a distributed lock; deploy with one worker until
transactional multi-worker arbitration is designed and verified.
"""
import asyncio
from weakref import WeakKeyDictionary

_locks = WeakKeyDictionary()


def mission_state_lock() -> asyncio.Lock:
    loop = asyncio.get_running_loop()
    lock = _locks.get(loop)
    if lock is None:
        lock = asyncio.Lock()
        _locks[loop] = lock
    return lock
