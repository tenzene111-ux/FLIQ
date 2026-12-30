import { SettingsSubpage } from "@/components/settings/SettingsSubpage";
import { PrivacyPolicyText } from "@/components/legal/LegalText";

export default function PrivacyPolicyPage() {
  return (
    <SettingsSubpage title="Privacy Policy">
      <PrivacyPolicyText />
    </SettingsSubpage>
  );
}
