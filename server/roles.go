package main

import "slices"

// Roles (highest first). "owner" is not stored per trip: it comes from config
// (HERMES_OWNER_EMAILS) and applies to every trip and the admin site.
//
//	owner               Sam: everything, every trip, admin site
//	admin               trip admin: everything on the trip + manage its people
//	member              view and edit plans and bookings
//	viewer_download     read-only; may open and download attachments, export the PDF
//	viewer_attachments  read-only; may open attachments in the browser, no downloads or export
//	viewer              read-only; plans only, no attachments
var tripRoles = []string{"viewer", "viewer_attachments", "viewer_download", "member", "admin"}

const roleOwner = "owner"

func roleRank(r string) int {
	if r == roleOwner {
		return len(tripRoles)
	}
	return slices.Index(tripRoles, r) // -1 for unknown
}

func validTripRole(r string) bool { return slices.Contains(tripRoles, r) }

func canEdit(r string) bool           { return roleRank(r) >= roleRank("member") }
func canManagePeople(r string) bool   { return roleRank(r) >= roleRank("admin") }
func canSeeAttachments(r string) bool { return roleRank(r) >= roleRank("viewer_attachments") }
func canDownload(r string) bool       { return roleRank(r) >= roleRank("viewer_download") }

// canAssign: you may give or take away roles up to your own level (a trip admin can
// make other admins, but nobody below owner can touch the owner).
func canAssign(actorRole, targetRole string) bool {
	return canManagePeople(actorRole) && roleRank(targetRole) <= roleRank(actorRole) && targetRole != roleOwner
}
