"""errors.py - Unified friendly database error messages (Member A: 50100-50199, Member B: 50200-50299)."""
import re

ERROR_MESSAGES = {
    # Core triggers (50001-50007)
    50001: "Incident date cannot be in the future.",
    50002: "Cannot close a safety recommendation without a response text.",
    50003: "Investigation start date cannot be in the future.",
    50004: "Investigation end date cannot be in the future.",
    50005: "Investigation cannot start before the incident date.",
    50006: "Incident date cannot be before the aircraft was built.",
    50007: "Incident date cannot be after its investigation started.",
    # Member A (50100-50199)
    50101: "Fatal crew count cannot exceed total fatalities on the incident.",
    50110: "An incident must have at least one cause.",
    50111: "An incident must have exactly one primary cause.",
    50112: "Selected sort option is not allowed.",
    50113: "Page number or page size is out of range.",
    50114: "Start year cannot be after end year.",
    50115: "Archive threshold must be at least 1 year.",
    50120: "Chat conversation not found.",
    50121: "You must join this conversation before sending messages.",
    50122: "This conversation is closed — new messages are blocked.",
    50123: "Message cannot be empty.",
    50124: "Reply target message does not belong to this conversation.",
    # Member B (50200-50299)
    50201: "Cannot close investigation until the incident has a primary cause.",
    50202: "Investigation details or dates are invalid.",
    50203: "Cannot assign investigator (investigation closed or duplicate team member).",
    50204: "Safety recommendation details or due date are invalid.",
    50205: "User account rules failed (duplicate username, role/airline mismatch, or invalid email).",
    50206: "Incident summary not found.",
    50210: "Cannot deactivate the last active Admin account.",
    50211: "Dropping core safety tables is blocked by database protection.",
    # Member B - Phase 2 (50350-50399)
    50350: "This case stage change is not allowed for the current stage or your role.",
    50351: "Direct stage change blocked: move cases through the allowed workflow stages.",
    50352: "Cannot open or update case (incident not triaged to Investigate, case already exists, or record missing).",
    50353: "An Adviser must be linked to an Accredited Representative on the same case.",
    50354: "This role can only be appointed for an organisation notified on this case.",
}


def friendly_error(exc, fallback=None):
    """Map a pyodbc error number to a friendly sentence, falling back cleanly."""
    txt = str(exc)
    m = re.search(r"\((\d{5})\)", txt)
    if m:
        code = int(m.group(1))
        if code in ERROR_MESSAGES:
            return ERROR_MESSAGES[code]
    return fallback or txt
