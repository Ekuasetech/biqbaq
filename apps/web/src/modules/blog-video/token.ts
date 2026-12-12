import { createCipheriv, createDecipheriv, randomBytes } from "node:crypto";

// The YouTube channel's refresh token, encrypted with AES-256-GCM before it is stored in the
// database (Q-85). The key (YOUTUBE_TOKEN_KEY, 32 random bytes in base64) lives only in the
// website's and the worker's settings on Render, never in the database or the browser.

const keyFrom = (base64: string) => {
  const key = Buffer.from(base64, "base64");
  if (key.length !== 32) throw new Error("YOUTUBE_TOKEN_KEY must be 32 bytes in base64");
  return key;
};

export function encryptToken(token: string, keyBase64: string): string {
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", keyFrom(keyBase64), iv);
  const data = Buffer.concat([cipher.update(token, "utf8"), cipher.final()]);
  return ["v1", iv.toString("base64"), cipher.getAuthTag().toString("base64"), data.toString("base64")].join(".");
}

export function decryptToken(stored: string, keyBase64: string): string {
  const [version, iv, tag, data] = stored.split(".");
  if (version !== "v1" || !iv || !tag || !data) throw new Error("Unknown token format");
  const decipher = createDecipheriv("aes-256-gcm", keyFrom(keyBase64), Buffer.from(iv, "base64"));
  decipher.setAuthTag(Buffer.from(tag, "base64"));
  return Buffer.concat([decipher.update(Buffer.from(data, "base64")), decipher.final()]).toString("utf8");
}
