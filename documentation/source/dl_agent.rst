.. set the default highlight for this file
.. highlight:: bash

.. _dl-agent:

==============
Dripline Agent
==============

Dripline includes an executable for sending dripline messages: ``dl-agent``.


Use
===

  ``> dl-agent [options] subcommand routing_key [value] [keyword arguments]``

The subcommand and routing key are required.

Commonly-used options will include the broker (``-b,--broker``, if not specified in the 
authentication file), the specifier (``-s,--specifier``), 
and the values (``-v,--values``, or positional after the routing key)

Options
-------

::

  -h,--help                     Print this help message and exit
  -c,--config TEXT:FILE         Config file filename
  -v,--verbose                  Increase verbosity
  -q,--quiet                    Decrease verbosity
  -V,--version                  Print the version message and exit
  -b,--broker TEXT              Set the dripline broker address
  -p,--port UINT                Set the port for communication with the dripline broker
  -u,--username TEXT            Specify the username for the rabbitmq broker
  --password TEXT               Specify a password for the rabbitmq broker -- NOTE: this will be plain text on the command line and may end up in your command history!
  --password-file TEXT          Specify a file (e.g. a secrets file) to be read in as the rabbitmq broker password
  --auth-file TEXT              Set the authentication file path
  --requests-exchange TEXT      Set the name of the requests exchange
  --alerts-exchange TEXT        Set the name of the alerts exchange
  --max-payload UINT            Set the maximum payload size (in bytes)
  --heartbeat-routing-key TEXT  Set the first token of heartbeat routing keys: [token].[origin]
  --max-connection-attempts UINT
                                Maximum number of times to attempt to connect to the broker
  -s,--specifier TEXT           Set the specifier
  -P,--payload TEXT ...         Add values to the payload
  --values TEXT ...             Add ordered values
  -t,--timeout UINT             Set the timeout for waiting for a reply (seconds)
  -k,--lockout-key TEXT         Set the lockout key to send with the message (for sending requests only)
  --suppress-output           
  --json-print                
  --pretty-print              
  --return-code UINT            Set the return code sent (for sending replies only)
  --return-msg TEXT             Set the return message sent (for sending replies only)
  --dry-run-msg               

Subcommands
-----------

The five dripline subcommands correspond to the three request operations, 
and two other message types (reply and alert):

* ``get``    Send an OP_GET request
* ``set``    Send an OP_SET request
* ``cmd``    Send an OP_CMD request
* ``reply``  Send a reply
* ``alert``  Send an alert

Routing Key
-----------

The routing key specifies the destination for the message and is required for each subcommand.

Note that the routing key does not appear in the top-level help, ``dl-agent -h``, because it's 
technically an option of the subcommand.  It will show up if using ``dl-agent subcommand -h``.

Values and Keyword Arguments
----------------------------

Positional arguments can be used to add to the values array in the payload and to other parts of the payload.

Arguments in the form [key]=[value] will be assumed to be keyword arguments.
Other arguments will be assumed to be entries in the values array.

The "key" portion of a keyword argument is an address that can specify both node and array locations.
For example, ``my.value.0=10`` would add this to the payload::

    my:
      value:
        - 10

One keyword argument is interpreted by the agent itself rather than being sent as part of the
payload:

* ``save=[filename]`` writes the *payload* of the reply to the given file.  The format is chosen
  from the file extension, so use ``.json`` or ``.yaml``.  Nothing is written if the reply has no
  payload.  This is the way to recover a payload that is too large to print conveniently, and
  unlike ``--json-print`` it writes only the payload, not the return code.


Exit Codes
==========

The exit code of ``dl-agent`` is the *class* of the dripline return code, that is, the return code
divided by 100:

=========  =============================================================
Exit code  Meaning
=========  =============================================================
0          Success (return code 0) **or a warning (return codes 1-5)**
1          AMQP error (100-102)
2          Resource error (200-203)
3          Service error (300-310)
4          Client error (400-404), including a reply timeout
9          Unhandled exception (999)
=========  =============================================================

.. warning::
   Because the mapping divides by 100, the warning return codes all have exit code **0**.  That
   includes ``warning_no_action_taken`` (1) and ``warning_offline`` (4), the latter meaning that
   the message was never sent at all.  A script that needs to distinguish success from a warning
   must read the return code itself, for example from the ``return_code`` field of
   ``dl-agent --json-print`` output, rather than relying on the exit code.

If the agent is interrupted (for instance with ctrl-c) while it is waiting for a reply, it exits
with a client error rather than reporting success, since no reply was received.


Authentication
==============

Communication with the RabbitMQ broker requires user/password authentication. 

See :ref:`Authentication<authentication>` for information on how to specify the broker and authentication information.
