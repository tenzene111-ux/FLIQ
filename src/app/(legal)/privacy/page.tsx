import { PrivacyPolicyText } from "@/components/legal/LegalText";

export const metadata = { title: "Privacy Policy · FLIQ" };

export default function PublicPrivacyPage() {
  return (
    <>
      <h1 className="px-4 pb-4 text-white text-lg font-bold">Privacy Policy</h1>
      <PrivacyPolicyText />
    </>
  );
}
