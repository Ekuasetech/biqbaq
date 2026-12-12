import { Fragment } from "react";
import { cn } from "@/lib/utils";

/**
 * Biqbaq's name with its q's in red, so they are not mistaken for g's (owner's request,
 * 2026-12-02). On navy backgrounds the q's use a lighter red, which stays readable there.
 */
export function Wordmark({ text = "Biqbaq", onDark = false, className }: { text?: string; onDark?: boolean; className?: string }) {
  return (
    <span className={className}>
      {[...text].map((letter, index) =>
        letter.toLowerCase() === "q" ? (
          <span key={index} className={cn(onDark ? "text-red-400" : "text-brand-red dark:text-red-400")}>{letter}</span>
        ) : (
          <Fragment key={index}>{letter}</Fragment>
        ),
      )}
    </span>
  );
}
