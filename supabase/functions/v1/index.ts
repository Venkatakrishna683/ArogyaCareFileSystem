import { createHandler } from "./handler.ts";
import { PhotonImage } from "npm:@cf-wasm/photon@0.4.0/node";

Deno.serve(createHandler({
  url: Deno.env.get("SUPABASE_URL"),
  anonKey: Deno.env.get("SUPABASE_ANON_KEY"),
  serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
  writerKey: Deno.env.get("KAN7_WRITER_KEY"),
  allowedOrigins: Deno.env.get("KAN7_ALLOWED_ORIGINS"),
  corsMode: Deno.env.get("KAN7_CORS_MODE"),
}, fetch, (bytes) => {
  const image = PhotonImage.new_from_byteslice(bytes);
  try {
    return { width: image.get_width(), height: image.get_height() };
  } finally {
    image.free();
  }
}));
