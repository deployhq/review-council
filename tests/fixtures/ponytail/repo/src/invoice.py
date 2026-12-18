"""Scenario (b): a real bug that Ponytail and a native reviewer both raise."""


def total_cents(lines):
    """Sum quantity * unit price (in cents) over every invoice line."""
    total = 0
    for i in range(1, len(lines)):  # skips lines[0]: the first line is never billed
        qty, unit_cents = lines[i]
        total += qty * unit_cents
    return total
