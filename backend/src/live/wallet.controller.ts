import { Controller, Get, Req } from '@nestjs/common';
import type { Request } from 'express';
import { prisma } from '../prisma/client.js';
import { PUBLIC_USER_SELECT, requireUser } from '../auth/session.js';
import { queryParam } from '../common/http.js';
import { getGiftCatalog, getOrCreateWallet } from '../core/wallet.js';

// Ports of the website's GET /api/gifts, GET /api/wallet and GET /api/wallet/transactions.

const PAGE_SIZE = 30;
@Controller()
export class WalletController {
  @Get('gifts')
  async gifts() {
    return { gifts: await getGiftCatalog() };
  }

  @Get('wallet')
  async wallet(@Req() req: Request) {
    const user = await requireUser(req);
    const [wallet, earned, spent] = await Promise.all([
      getOrCreateWallet(user.id),
      prisma.giftTransaction.aggregate({ where: { recipientId: user.id }, _sum: { diamondAmount: true } }),
      prisma.giftTransaction.aggregate({ where: { senderId: user.id }, _sum: { coinAmount: true } }),
    ]);
    return {
      balance: wallet.balance,
      diamonds: wallet.diamonds,
      totalEarned: earned._sum.diamondAmount ?? 0, // diamonds received from gifts
      totalSpent: spent._sum.coinAmount ?? 0,
    };
  }

  @Get('wallet/transactions')
  async transactions(@Req() req: Request) {
    const user = await requireUser(req);
    const offset = Math.max(0, parseInt(queryParam(req, 'offset') || '0', 10) || 0);
    const fetchLimit = offset + PAGE_SIZE;

    const [giftRows, purchaseRows] = await Promise.all([
      prisma.giftTransaction.findMany({
        where: { OR: [{ senderId: user.id }, { recipientId: user.id }] },
        include: {
          sender: { select: PUBLIC_USER_SELECT },
          recipient: { select: PUBLIC_USER_SELECT },
          gift: { select: { name: true, emoji: true } },
          liveStream: { select: { id: true, title: true, status: true } },
        },
        orderBy: { createdAt: 'desc' },
        take: fetchLimit,
      }),
      prisma.coinPurchase.findMany({
        where: { userId: user.id, status: 'completed' },
        include: { package: { select: { name: true } } },
        orderBy: { createdAt: 'desc' },
        take: fetchLimit,
      }),
    ]);

    const merged = [
      ...giftRows.map((t) => ({
        id: t.id,
        kind: 'gift' as const,
        direction: (t.senderId === user.id ? 'sent' : 'received') as 'sent' | 'received',
        otherUser: t.senderId === user.id ? t.recipient : t.sender,
        gift: t.gift,
        quantity: t.quantity,
        coinAmount: t.coinAmount,
        diamondAmount: t.diamondAmount,
        liveStream: t.liveStream,
        createdAt: t.createdAt,
      })),
      ...purchaseRows.map((p) => ({
        id: p.id,
        kind: 'purchase' as const,
        packageName: p.package.name,
        coinAmount: p.coinAmount,
        priceCents: p.priceCents,
        currency: p.currency,
        createdAt: p.completedAt ?? p.createdAt,
      })),
    ].sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime());

    const transactions = merged.slice(offset, offset + PAGE_SIZE).map((t) => ({ ...t, createdAt: t.createdAt.toISOString() }));
    return { transactions, nextOffset: merged.length > offset + PAGE_SIZE ? offset + PAGE_SIZE : null };
  }
}
