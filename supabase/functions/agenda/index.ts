// Fonction Supabase "agenda" (2026-12-03) : agenda commun au format iCal
// (remises d'offre + visites des AO en cours), auquel Google Agenda
// s'abonne via « Autres agendas → À partir de l'URL ».
//
//   https://<projet>.supabase.co/functions/v1/calendar?token=<jeton>
//   (déployée sous le nom "calendar" dans le Dashboard le 2026-12-03)
//   + &service=Commerce (ou Travaux) pour ne garder qu'un service.
//
// Le jeton est dans public.agenda_config (supabase/migrate_agenda.sql) : sans
// lui, rien n'est renvoyé. Google n'envoie pas d'en-tête d'authentification :
// la fonction doit être déployée SANS vérification JWT ("Verify JWT" décoché).
// Elle lit la base avec la clé service_role, fournie automatiquement par
// Supabase aux fonctions (aucun secret à saisir).
//
// Déploiement (une fois) : Dashboard Supabase → Edge Functions → Deploy a new
// function → Via Editor → nom "agenda" → coller ce fichier → Deploy, puis
// dans les réglages de la fonction décocher "Enforce JWT Verification".

import { createClient } from "jsr:@supabase/supabase-js@2";

const APP_URL = "https://leotis85.github.io/crm-ao-veolia/crm.html";
const AO_SERVICES = ["Commerce", "Travaux"];
// Phases d'avant étude : pas encore de vraie date à tenir.
const PRE_ETUDE = ["a_venir", "a_faire"];

// Texte iCal : antislash, virgule, point-virgule et retours à la ligne échappés.
function esc(text: string): string {
  return (text || "")
    .replace(/\\/g, "\\\\")
    .replace(/\n/g, "\\n")
    .replace(/,/g, "\\,")
    .replace(/;/g, "\\;");
}

// Lignes de 75 octets maximum (RFC 5545), suite précédée d'un espace.
function fold(line: string): string {
  const bytes = new TextEncoder().encode(line);
  if (bytes.length <= 75) return line;
  const parts: string[] = [];
  let current = "";
  for (const ch of line) {
    const limit = parts.length ? 74 : 75;
    if (new TextEncoder().encode(current + ch).length > limit) {
      parts.push(current);
      current = ch;
    } else {
      current += ch;
    }
  }
  parts.push(current);
  return parts.join("\r\n ");
}

function ymd(date: string): string {
  return date.slice(0, 10).replace(/-/g, "");
}

function nextDay(date: string): string {
  const d = new Date(date.slice(0, 10) + "T00:00:00Z");
  d.setUTCDate(d.getUTCDate() + 1);
  return d.toISOString().slice(0, 10).replace(/-/g, "");
}

function stampNow(): string {
  return new Date().toISOString().replace(/[-:]/g, "").replace(/\.\d+Z$/, "Z");
}

Deno.serve(async (req) => {
  const url = new URL(req.url);
  const token = url.searchParams.get("token") || "";
  const serviceFilter = url.searchParams.get("service") || "";

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );

  const { data: config } = await supabase.from("agenda_config").select("token").eq("id", true).maybeSingle();
  if (!config || !token || token !== config.token) {
    return new Response("Adresse d'agenda invalide.", { status: 403 });
  }

  const { data: aos, error } = await supabase
    .from("aos")
    .select("id, nom_projet, service, phase, resultat, date_remise, date_visite, assigne_a, lieu")
    .eq("resultat", "En cours");
  if (error) return new Response("Erreur de lecture.", { status: 500 });

  const lines: string[] = [
    "BEGIN:VCALENDAR",
    "VERSION:2.0",
    "PRODID:-//CRM Veolia NA//Agenda//FR",
    "CALSCALE:GREGORIAN",
    "METHOD:PUBLISH",
    `X-WR-CALNAME:${esc(serviceFilter ? `CRM Veolia – ${serviceFilter}` : "CRM Veolia – Remises et visites")}`,
    "X-WR-TIMEZONE:Europe/Paris",
    // Suggestion de rafraîchissement (Google décide en réalité du rythme).
    "REFRESH-INTERVAL;VALUE=DURATION:PT6H",
    "X-PUBLISHED-TTL:PT6H",
  ];
  const dtstamp = stampNow();

  for (const ao of aos || []) {
    const services: string[] = ao.service || [];
    const svc = services[0] || "";
    // Remises / visites : AO commerciaux (Commerce, Travaux, ou sans service).
    if (svc && !AO_SERVICES.includes(svc)) continue;
    if (serviceFilter && svc && svc !== serviceFilter) continue;
    const nom = ao.nom_projet || "(sans nom)";
    const assignes = (ao.assigne_a || []).join(", ");
    const description = [
      svc ? `Service : ${svc}` : "",
      assignes ? `Assignés : ${assignes}` : "",
      ao.lieu ? `Lieu : ${ao.lieu}` : "",
      `Ouvrir le CRM : ${APP_URL}`,
    ].filter(Boolean).join("\n");

    const events: { kind: string; label: string; date: string }[] = [];
    if (ao.date_remise && !PRE_ETUDE.includes(ao.phase)) events.push({ kind: "remise", label: "Remise", date: ao.date_remise });
    if (ao.date_visite) events.push({ kind: "visite", label: "Visite", date: ao.date_visite });

    for (const ev of events) {
      lines.push(
        "BEGIN:VEVENT",
        `UID:${ao.id}-${ev.kind}@crm-veolia-na`,
        `DTSTAMP:${dtstamp}`,
        `DTSTART;VALUE=DATE:${ymd(ev.date)}`,
        `DTEND;VALUE=DATE:${nextDay(ev.date)}`,
        `SUMMARY:${esc(`${ev.label} – ${nom}${svc && !serviceFilter ? ` (${svc})` : ""}`)}`,
        `DESCRIPTION:${esc(description)}`,
        ...(ao.lieu ? [`LOCATION:${esc(ao.lieu)}`] : []),
        "TRANSP:TRANSPARENT",
        "END:VEVENT",
      );
    }
  }
  lines.push("END:VCALENDAR");

  return new Response(lines.map(fold).join("\r\n") + "\r\n", {
    headers: {
      "Content-Type": "text/calendar; charset=utf-8",
      "Cache-Control": "no-cache",
    },
  });
});
