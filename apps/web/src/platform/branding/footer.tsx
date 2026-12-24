import { usePreferences } from "../providers";
import { useBranding } from "./provider";

function safeHttpUrl(raw?: string | null): string | undefined {
  if (!raw) return undefined;
  try {
    const parsed = new URL(raw);
    return parsed.protocol === "http:" || parsed.protocol === "https:" ? parsed.href : undefined;
  } catch {
    return undefined;
  }
}

export function BrandFooter() {
  const branding = useBranding();
  const { t } = usePreferences();
  const githubHref = safeHttpUrl(branding.githubLinkUrl);
  const helpHref = safeHttpUrl(branding.helpLinkUrl);

  return (
    <>
      <div>
        {branding.footerCopyright ||
          `© ${branding.copyrightStartYear} ${branding.companyName || branding.websiteName}`}
      </div>
      {branding.footerIcp && <div>{branding.footerIcp}</div>}
      {branding.footerPoliceBeian && <div>{branding.footerPoliceBeian}</div>}
      <div>
        {branding.githubLinkEnabled && githubHref && (
          <a href={githubHref} target="_blank" rel="noopener noreferrer">
            GitHub
          </a>
        )}
        {branding.helpLinkEnabled && helpHref && (
          <a
            href={helpHref}
            target="_blank"
            rel="noopener noreferrer"
            style={{ marginInlineStart: 16 }}
          >
            {t("helpLink")}
          </a>
        )}
      </div>
    </>
  );
}
