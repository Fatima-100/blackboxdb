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
    # Member A - Phase 2 (50300-50349)
    50300: "An occurrence with fatalities must be classed as Accident (Annex 13).",
    50301: "Occurrence date/time (UTC) cannot be in the future.",
    50302: "Notification not found or already triaged.",
    50303: "An Accident or Serious Incident cannot be Not Investigated without delegation and a reason.",
    50304: "Raw intake notification fields are immutable after triage.",
    50305: "Custody transfer source organisation does not match the current holder.",
    50306: "Chain of custody is append-only; rows cannot be modified or deleted.",
    50307: "Lab read-outs can only be recorded for FDR or CVR evidence items.",
    50308: "Access denied: protected evidence (CVR / Witness Statement) is restricted to the investigation team.",
    50309: "Linked evidence item does not belong to this investigation case.",
    50310: "Reporting organisation does not exist in ref.Organization.",
    50311: "Read-out laboratory must be an InvestigationBody or Other organisation.",
    50312: "Closed case is read-only: evidence, custody, and findings cannot be changed.",
    50313: "Only Admin may mark an ICAO submission as Sent.",
    50314: "Investigation case not found.",
    # Member A - Phase 3 (50400-50449)
    50400: "Corroborating evidence item must belong to the same investigation case.",
    50401: "First responder arrival time cannot precede notification time or occurrence date.",
    50402: "Two-person integrity: the user confirming custody receipt cannot be the initiator.",
    50403: "An occurrence with Fatal counts in the Injury Matrix must be classed as Accident.",
    50404: "This aircraft or CICTT event-chain category is already linked to the occurrence.",
    # Member B - Phase 2 (50350-50399)
    50350: "This case stage change is not allowed for the current stage or your role.",
    50351: "Direct stage change blocked: move cases through the allowed workflow stages.",
    50352: "Cannot open or update case (incident not triaged to Investigate, case already exists, or record missing).",
    50353: "An Adviser must be linked to an Accredited Representative on the same case.",
    50354: "This role can only be appointed for an organisation notified on this case.",
    50355: "An Interim Statement can only be issued after 12 months from the occurrence date.",
    50356: "Only a Draft Final report in Draft status can be sent for consultation.",
    50357: "Comment or participant does not belong to this case's consultation report.",
    50358: "Consultation comment window is closed — comments cannot be submitted after the deadline.",
    50359: "Cannot publish Final report: a Preliminary report must be issued first.",
    50360: "Cannot publish Final report: at least one Cause finding must be recorded.",
    50361: "Cannot publish Final report: all consultation comments must have a decision first.",
    50362: "Only the addressee organisation (or Admin) may submit a response to this recommendation.",
    50363: "Cannot close case: at least one safety recommendation is still Open with no response.",
    50364: "Closed case is read-only: reports, comments, and participants cannot be modified.",
    # Member B - Phase 3 (50450-50499)
    50450: "Police / Judicial waiver rule: only Admin may approve §5.12 waivers, and protected items require an approved waiver.",
    50451: "Reopening a closed case (§5.13) requires Admin role, CLOSED stage, and a written new-evidence justification.",
    50452: "Urgent safety recommendations (§6.8) may only be issued during active investigation stages (EVIDENCE, PRELIM, ANALYSIS, DRAFT).",
    50453: "Rule R20 (Doc 9998): Victims' families must receive a pre-release briefing before publishing a fatal Final Report.",
    50454: "Invalid delegation or State of Citizens involvement parameters.",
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
