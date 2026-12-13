import { Controller, Get, Req } from '@nestjs/common';
import type { Request } from 'express';
import { prisma } from '../prisma/client.js';
import { requireUser } from '../auth/session.js';
import { getGiftCatalog, getOrCreateWallet } from '../core/wallet.js';

// Ports of the website's GET /api/gifts and GET /api/wallet.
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
}
