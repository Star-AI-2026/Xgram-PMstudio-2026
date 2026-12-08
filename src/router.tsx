import { QueryClient } from "@tanstack/react-query";
import { createRouter } from "@tanstack/react-router";
import { routeTree } from "./routeTree.gen";

export const getRouter = () => {
  const queryClient = new QueryClient();

  const router = createRouter({
    routeTree,
    basepath: "/Xgram-PMstudio-2026",
    context: { queryClient },
    // Chat/sidebar/message panes manage their own scroll positions. Do not let
    // router-level restoration replay scrollTop on the messenger shell.
    scrollRestoration: false,
    defaultPreloadStaleTime: 0,
  });

  return router;
};
