import { Controller, Get, Req } from '@nestjs/common';
import type { Request } from 'express';
import { currentUser } from './session.js';

// GET /api/auth/me, same as the website. Sign-up, sign-in and the rest of
// /api/auth stay on the website until Phase 3 (Supabase Auth).
@Controller('auth')
export class AuthController {
  @Get('me')
  async me(@Req() req: Request) {
    return { user: await currentUser(req) };
  }
}
