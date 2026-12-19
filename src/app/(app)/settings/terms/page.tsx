import { SettingsSubpage } from "@/components/settings/SettingsSubpage";
import { TermsText } from "@/components/legal/LegalText";

export default function TermsPage() {
  return (
    <SettingsSubpage title="Terms of Service">
      <TermsText />
    </SettingsSubpage>
  );
}
