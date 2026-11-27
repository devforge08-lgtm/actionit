"use server";

import { redirect } from "next/navigation";
import { createClient, getSessionUser } from "@/lib/supabase/server";

function slugify(s: string) {
  return s.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 60);
}

export async function createGig(formData: FormData) {
  const supabase = await createClient();
  const user = await getSessionUser(supabase);
  if (!user) redirect("/login");

  const { data: company } = await supabase
    .from("companies").select("id").eq("owner_id", user.id).single();
  if (!company) return { error: "Only company accounts can post gigs" };

  const title = String(formData.get("title") ?? "").trim();
  const description = String(formData.get("description") ?? "").trim();
  const deliverables = String(formData.get("deliverables") ?? "").trim() || null;
  const reward_type = String(formData.get("reward_type") ?? "paid");
  const amountRaw = String(formData.get("reward_amount") ?? "").trim();
  const reward_amount = reward_type === "paid" && amountRaw ? Number(amountRaw) : null;
  const deadlineRaw = String(formData.get("deadline") ?? "");
  const deadline = deadlineRaw ? new Date(deadlineRaw + "T23:59:59+05:30").toISOString() : null;
  const is_remote = formData.get("is_remote") === "on";
  const location = String(formData.get("location") ?? "").trim() || null;
  const publish = formData.get("intent") === "publish";

  if (title.length < 5) return { error: "Title should be at least 5 characters" };
  if (description.length < 20) return { error: "Description should be at least 20 characters" };
  if (reward_amount !== null && (isNaN(reward_amount) || reward_amount < 0))
    return { error: "Enter a valid reward amount" };

  const slug = `${slugify(title)}-${Math.random().toString(36).slice(2, 6)}`;

  const { error } = await supabase.from("gigs").insert({
    company_id: company.id,
    title, slug, description, deliverables,
    reward_type, reward_amount, deadline, is_remote, location,
    status: publish ? "published" : "draft",
  });
  if (error) return { error: error.message };

  redirect("/company/gigs");
}

export async function setGigStatus(gigId: string, status: "draft" | "published" | "closed") {
  const supabase = await createClient();
  const { error } = await supabase.from("gigs").update({ status }).eq("id", gigId);
  if (error) return { error: gigErrorMessage(error.message) };
  redirect("/company/gigs");
}

export async function deleteGig(gigId: string) {
  const supabase = await createClient();
  const user = await getSessionUser(supabase);
  if (!user) redirect("/login");

  // The database only lets the owner delete a gig nobody has applied to
  const { data, error } = await supabase.from("gigs").delete().eq("id", gigId).select("id");
  if (error) return { error: error.message };
  if (!data?.length) return { error: "This gig already has applicants, so it can only be closed" };
  redirect("/company/gigs");
}

// Readable text for the checks in gig_and_role_guards.sql
function gigErrorMessage(message: string) {
  if (message.includes("status_change_not_allowed"))
    return "This gig can't be moved to that status. A full gig, a gig past its deadline, or a gig with a winner can't be reopened.";
  if (message.includes("reward_locked")) return "Students have already applied, so the reward can't change";
  if (message.includes("deadline_only_later")) return "Students have already applied, so the deadline can only move later";
  if (message.includes("field_locked")) return "That part of the gig can't be changed";
  return message;
}
