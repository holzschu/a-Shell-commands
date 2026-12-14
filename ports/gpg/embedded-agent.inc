/* Included by agent/gpg-agent.c. One agent per standalone CLI process.
   gpg has already initialized Libgcrypt, nPth and the Assuan I/O clamps. */
static npth_t embedded_thread;
static int embedded_started;

static void *
serve_embedded_agent (void *arg)
{
  ctrl_t ctrl = arg;
  extern void ashell_gpg_agent_socket (int);
  ashell_gpg_agent_socket (ctrl->thread_startup.fd);

  start_command_handler (ctrl, GNUPG_INVALID_FD, ctrl->thread_startup.fd);
  ashell_gpg_agent_socket (-1);
  agent_deinit_default_ctrl (ctrl);
  xfree (ctrl);
  deinitialize_module_cache ();
  session_env_release (opt.startup_env);
  return NULL;
}

gpg_error_t
embedded_agent_connect (assuan_context_t *result)
{
  int fd[2], rc;
  assuan_context_t client;
  ctrl_t ctrl;
  gpg_error_t err;

  if (embedded_started)
    return gpg_error (GPG_ERR_CONFLICT);
  err = assuan_new (&client);
  if (err)
    return err;
  if (socketpair (AF_UNIX, SOCK_STREAM, 0, fd))
    {
      err = gpg_error_from_syserror ();
      assuan_release (client);
      return err;
    }

  int on = 1;
  if (setsockopt (fd[0], SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on)
      || setsockopt (fd[1], SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on))
    {
      err = gpg_error_from_syserror ();
      close (fd[0]);
      close (fd[1]);
      assuan_release (client);
      return err;
    }
  parse_rereadable_options (NULL, 0);
  opt.disable_daemon[DAEMON_SCD] = 1;
  opt.allow_external_cache = 0;
  opt.startup_env = session_env_new ();
  ctrl = xcalloc (1, sizeof *ctrl);
  ctrl->session_env = session_env_new ();
  if (!opt.startup_env || !ctrl->session_env)
    log_fatal ("cannot allocate agent environment\n");
  ctrl->thread_startup.fd = fd[1];
  ctrl->pinentry_mode = PINENTRY_MODE_ERROR;
  create_directories ();
  initialize_module_cache ();
  initialize_module_call_pinentry ();
  initialize_module_daemon ();
  initialize_module_trustlist ();
  agent_init_default_ctrl (ctrl);

  rc = npth_create (&embedded_thread, NULL, serve_embedded_agent, ctrl);
  if (rc)
    {
      close (fd[0]);
      close (fd[1]);
      assuan_release (client);
      agent_deinit_default_ctrl (ctrl);
      xfree (ctrl);
      deinitialize_module_cache ();
      session_env_release (opt.startup_env);
      return gpg_error_from_errno (rc);
    }
  embedded_started = 1;
  err = assuan_socket_connect_fd (client, fd[0], 0);
  if (err)
    assuan_release (client);
  else
    *result = client;
  return err;
}

void
embedded_agent_join (void)
{
  if (embedded_started && npth_join (embedded_thread, NULL))
    log_fatal ("cannot join embedded agent\n");
}
