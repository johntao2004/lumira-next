"use client";
import Markdown from "react-markdown";

/** Common text renderer. Raw HTML is excluded; links use react-markdown's safe URL transform. */
export function MarkdownContent({
  children,
  allowImages = true,
  className = "markdown-content",
}: {
  children: string;
  allowImages?: boolean;
  className?: string;
}) {
  return (
    <div className={className} style={{ overflowWrap: "anywhere" }}>
      <Markdown
        skipHtml
        components={{
          img: allowImages
            ? ({ src, alt }) => <img src={src} alt={alt ?? ""} loading="lazy" style={{ maxWidth: "100%", height: "auto" }} />
            : ({ alt }) => <span>{alt}</span>,
          a: ({ children: linkText, href }) => <a href={href} target="_blank" rel="noopener noreferrer">{linkText}</a>,
          pre: ({ children: code }) => <pre style={{ overflowX: "auto", whiteSpace: "pre" }}>{code}</pre>,
        }}
      >
        {children}
      </Markdown>
    </div>
  );
}
