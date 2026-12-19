import { ArgumentsHost, Catch, ExceptionFilter, HttpException } from '@nestjs/common';
import type { Response } from 'express';

/** Errors in the website's shape, { error: "message" }, so the app reads them the same way. */
@Catch()
export class ApiErrorFilter implements ExceptionFilter {
  catch(exception: unknown, host: ArgumentsHost) {
    const res = host.switchToHttp().getResponse<Response>();
    if (exception instanceof HttpException) {
      const body = exception.getResponse();
      const status = exception.getStatus();
      if (typeof body === 'object' && body && !('statusCode' in body)) return res.status(status).json(body);
      const message = typeof body === 'string' ? body : (body as { message?: unknown })?.message;
      return res.status(status).json({ error: typeof message === 'string' ? message : 'Something went wrong' });
    }
    console.error(exception);
    return res.status(500).json({ error: 'Something went wrong' });
  }
}
