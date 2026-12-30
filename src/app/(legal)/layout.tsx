import Link from "next/link";

// Public pages (no sign-in) that app stores link to.
export default function LegalLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className="min-h-screen w-full bg-background">
      <div className="max-w-lg mx-auto w-full">
        <div className="px-4 pt-6 pb-2">
          <Link href="/" className="text-white text-xl font-extrabold tracking-tight">
            FLIQ
          </Link>
        </div>
        {children}
      </div>
    </div>
  );
}
