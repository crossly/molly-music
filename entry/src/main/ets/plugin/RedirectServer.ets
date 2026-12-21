/**
 * Local loopback HTTP redirect server for OAuth sign-in flows (`host.waitForRedirect`).
 * Listens on 127.0.0.1:<port> using HarmonyOS NetworkKit TCPSocketServer.
 * Strict ArkTS compliant.
 */

import { socket } from '@kit.NetworkKit';
import { RedirectOptions } from '../model/MusicModels';
import { stringToUtf8Bytes, utf8BytesToString } from './CryptoUtil';

const DEFAULT_TIMEOUT_MS = 5 * 60 * 1000;
const DEFAULT_PAGE_TEXT = "You're signed in. You can close this page.";
const MAX_OPEN_CLIENTS = 16;

export interface RedirectCancelHandle {
  cancel: () => void;
}

interface ParsedRequestTarget {
  path: string;
  query: Record<string, string>;
}

function decodeQueryComponent(raw: string): string {
  const spaced = raw.replace(/\+/g, ' ');
  try {
    return decodeURIComponent(spaced);
  } catch (_) {
    return spaced;
  }
}

function parseQueryString(qs: string): Record<string, string> {
  const result: Record<string, string> = {};
  if (qs.length === 0) {
    return result;
  }
  const parts = qs.split('&');
  for (let i = 0; i < parts.length; i++) {
    const part = parts[i];
    if (part.length === 0) {
      continue;
    }
    const eq = part.indexOf('=');
    if (eq >= 0) {
      const k = decodeQueryComponent(part.substring(0, eq));
      const v = decodeQueryComponent(part.substring(eq + 1));
      result[k] = v;
    } else {
      result[decodeQueryComponent(part)] = '';
    }
  }
  return result;
}

function parseHttpRequestLine(rawRequest: string): ParsedRequestTarget | null {
  const lineEnd = rawRequest.indexOf('\n');
  const firstLine = (lineEnd >= 0 ? rawRequest.substring(0, lineEnd) : rawRequest).trim();
  const parts = firstLine.split(' ');
  if (parts.length < 2) {
    return null;
  }
  const target = parts[1];
  const qIdx = target.indexOf('?');
  const pathPart = qIdx >= 0 ? target.substring(0, qIdx) : target;
  const queryPart = qIdx >= 0 ? target.substring(qIdx + 1) : '';
  return {
    path: pathPart.length > 0 ? pathPart : '/',
    query: parseQueryString(queryPart)
  };
}

function normalizePath(p: string): string {
  const trimmed = p.trim();
  if (trimmed.length === 0) {
    return '/';
  }
  return trimmed.startsWith('/') ? trimmed : `/${trimmed}`;
}

function isHtmlBody(bodyText: string): boolean {
  const trimmed = bodyText.trim().toLowerCase();
  return trimmed.startsWith('<!doctype') || trimmed.startsWith('<html') || trimmed.startsWith('<');
}

function buildHttpResponse(statusLine: string, bodyText: string): string {
  const bodyBytes = stringToUtf8Bytes(bodyText);
  const html = isHtmlBody(bodyText);
  const contentType = html ? 'text/html; charset=utf-8' : 'text/plain; charset=utf-8';
  const cspHeader = html ? 'Content-Security-Policy: sandbox\r\n' : '';
  return (
    `HTTP/1.1 ${statusLine}\r\n` +
    `Content-Type: ${contentType}\r\n` +
    cspHeader +
    `Content-Length: ${bodyBytes.length}\r\n` +
    'Connection: close\r\n' +
    '\r\n' +
    bodyText
  );
}

export async function waitForLocalRedirect(
  opts: RedirectOptions,
  cancelHandle?: RedirectCancelHandle
): Promise<Record<string, string>> {
  const port = Math.floor(opts.port);
  if (!Number.isFinite(port) || port <= 0 || port > 65535) {
    throw new Error(`Invalid redirect port: ${opts.port}`);
  }
  const expectedPath = opts.path && opts.path.trim().length > 0 ? normalizePath(opts.path) : '';
  const timeoutMs = opts.timeout !== undefined && opts.timeout > 0 ? opts.timeout : DEFAULT_TIMEOUT_MS;
  const pageText = opts.page && opts.page.length > 0 ? opts.page : DEFAULT_PAGE_TEXT;

  let cancelled = false;
  if (cancelHandle !== undefined) {
    cancelHandle.cancel = (): void => {
      cancelled = true;
    };
  }

  const server: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
  const listenAddr: socket.NetAddress = {
    address: '127.0.0.1',
    port,
    family: 1
  };

  try {
    await server.listen(listenAddr);
  } catch (listenErr) {
    try {
      server.close().catch(() => {});
    } catch (_) {
      // ignore
    }
    throw listenErr instanceof Error ? listenErr : new Error(String(listenErr));
  }

  if (cancelled) {
    try {
      server.close().catch(() => {});
    } catch (_) {
      // ignore
    }
    throw new Error('Redirect wait cancelled');
  }

  return new Promise<Record<string, string>>((resolve, reject) => {
    let settled = false;
    let timerId: number = -1;
    const openClients: Set<socket.TCPSocketConnection> = new Set<socket.TCPSocketConnection>();

    const closeClient = (client: socket.TCPSocketConnection): void => {
      openClients.delete(client);
      try {
        client.off('message');
      } catch (_) {
        // ignore
      }
      try {
        client.off('error');
      } catch (_) {
        // ignore
      }
      try {
        client.off('close');
      } catch (_) {
        // ignore
      }
      try {
        client.close().catch(() => {});
      } catch (_) {
        // ignore
      }
    };

    const cleanup = (): void => {
      if (timerId !== -1) {
        clearTimeout(timerId);
        timerId = -1;
      }
      try {
        server.off('connect');
      } catch (_) {
        // ignore
      }
      try {
        server.off('error');
      } catch (_) {
        // ignore
      }
      const remaining: socket.TCPSocketConnection[] = [];
      openClients.forEach((c: socket.TCPSocketConnection) => {
        remaining.push(c);
      });
      openClients.clear();
      for (let i = 0; i < remaining.length; i++) {
        closeClient(remaining[i]);
      }
      try {
        server.close().catch(() => {});
      } catch (_) {
        // ignore on older API versions
      }
    };

    const finishResolve = (query: Record<string, string>): void => {
      if (settled) {
        return;
      }
      settled = true;
      cleanup();
      resolve(query);
    };

    const finishReject = (err: Error): void => {
      if (settled) {
        return;
      }
      settled = true;
      cleanup();
      reject(err);
    };

    if (cancelHandle !== undefined) {
      cancelHandle.cancel = (): void => {
        cancelled = true;
        finishReject(new Error('Redirect wait cancelled'));
      };
    }

    timerId = setTimeout(() => {
      finishReject(new Error('Timed out waiting for sign-in redirect'));
    }, timeoutMs);

    try {
      server.on('error', (err: Error) => {
        const msg = err && err.message && err.message.length > 0 ? err.message : 'Redirect server socket error';
        finishReject(new Error(msg));
      });
    } catch (_) {
      // ignore if unsupported on older runtime
    }

    server.on('connect', (client: socket.TCPSocketConnection) => {
      if (settled || openClients.size >= MAX_OPEN_CLIENTS) {
        closeClient(client);
        return;
      }
      openClients.add(client);
      let received = '';
      let handled = false;

      client.on('close', () => {
        openClients.delete(client);
      });

      client.on('message', (info: socket.SocketMessageInfo) => {
        if (handled) {
          return;
        }
        const chunk = utf8BytesToString(new Uint8Array(info.message));
        received += chunk;
        // Wait until request line (or headers) received
        if (received.indexOf('\n') < 0 && received.length < 4096) {
          return;
        }
        handled = true;
        const parsed = parseHttpRequestLine(received);
        if (!parsed) {
          const badReq: socket.TCPSendOptions = {
            data: buildHttpResponse('400 Bad Request', 'Bad Request')
          };
          client.send(badReq).catch(() => {}).finally(() => {
            closeClient(client);
          });
          return;
        }

        if (expectedPath.length > 0 && normalizePath(parsed.path) !== expectedPath) {
          const notFound: socket.TCPSendOptions = {
            data: buildHttpResponse('404 Not Found', 'Not Found')
          };
          client.send(notFound).catch(() => {}).finally(() => {
            closeClient(client);
          });
          return;
        }

        const okResp: socket.TCPSendOptions = {
          data: buildHttpResponse('200 OK', pageText)
        };
        client.send(okResp).catch(() => {}).finally(() => {
          closeClient(client);
          finishResolve(parsed.query);
        });
      });

      client.on('error', () => {
        closeClient(client);
      });
    });
  });
}
