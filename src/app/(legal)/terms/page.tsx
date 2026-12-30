import { TermsText } from "@/components/legal/LegalText";

export const metadata = { title: "Terms of Service · FLIQ" };

export default function PublicTermsPage() {
  return (
    <>
      <h1 className="px-4 pb-4 text-white text-lg font-bold">Terms of Service</h1>
      <TermsText />
    </>
  );
}
