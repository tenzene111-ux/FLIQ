/** FLIQ's coin, used everywhere coins are shown. */
export function CoinIcon({ size = "1.2em", className = "" }: { size?: number | string; className?: string }) {
  return (
    // eslint-disable-next-line @next/next/no-img-element
    <img src="/coin.png" alt="coins" draggable={false} style={{ width: size, height: size }} className={`inline-block shrink-0 ${className}`} />
  );
}
