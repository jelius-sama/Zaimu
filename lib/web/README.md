# Zaimu Frontend

This repository contains the **frontend side of the Zaimu service**. It is a client-rendered SolidJS application that presents the Zaimu pages and routes in the browser. Authentication decisions and other security-critical behavior belong to the Zaimu backend; this frontend is the interface to that service.

## Architecture

The app is client-side rendered. The static HTML provides the mounting element; Solid creates the page content in the browser.

### Routes

| Path | Page | Purpose |
|---|---|---|
| `/` | `pages/sign-in.tsx` | Sign-in page |
| `/otp` | `pages/otp.tsx` | One-time passcode page |
| `/pow` | `pages/pow.tsx` | Proof-of-work page |
| `/error` | `pages/error.tsx` | Error page |
| `/blocked` | `pages/blocked.tsx` | Blocked-access page |
| `*404` | `pages/not-found.tsx` | Fallback for unmatched routes |

Routes are declared in `main.tsx` using the router and Solid’s `lazy()` helper. Each page should have a default export so the lazy import can load it.

### Source files

- `index.html` — Browser document, app mount point, and links to the generated CSS and JavaScript.
- `main.tsx` — Application entry point, router configuration, and Solid render call.
- `pages/*.tsx` — Individual route components.
- `styles/input.css` — Tailwind CSS entry point and source-scanning configuration.
- `Makefile` — Build rules for compiling TSX, bundling JavaScript, and generating CSS.

### Build pipeline

The build is split into three stages:

1. **Babel** compiles the TSX files with the Solid Babel plugin. The Solid plugin is needed to compile Solid’s JSX correctly; esbuild’s default JSX transform targets React.
2. **esbuild** bundles the compiled entry point and dependencies. ESM code splitting keeps lazy-loaded route code in separate chunks. Minification is enabled for the output.
3. **Tailwind CLI** scans the project source for utility classes and generates `dist/styles.css`.

The browser loads the generated entry bundle and CSS. Route chunks are emitted under `dist/` and loaded through the dynamic imports produced by the router’s lazy routes.

Build with:

```sh
make
```

## Styling

Tailwind is driven by `styles/input.css`, which imports Tailwind and configures source scanning. Put shared styling foundations and reusable CSS there; use Tailwind classes in the page components for page-specific layout and presentation.

## Security boundary

This project is the Zaimu **frontend**. Client-side routing, UI state, and browser code must not be treated as security enforcement. The Zaimu service/backend must validate requests and enforce authentication and authorization independently of what the frontend displays.
