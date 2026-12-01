/* static/chat.js - A15: Shared Incident Chat controller (Member A)
   Used by both the chat panel on /incident/<id> and the /chat inbox workspace.
   Polls /api/chat/<id>/new every 3 seconds and updates the top-bar unread badge. */
(function (window) {
  'use strict';

  function esc(s) {
    var d = document.createElement('div');
    d.textContent = s == null ? '' : String(s);
    return d.innerHTML;
  }

  function fmtTime(iso) {
    if (!iso) return '';
    return String(iso).replace('T', ' ').slice(0, 16);
  }

  function refreshTopBadge(forcedCount) {
    var apply = function (n) {
      ['top-chat-badge', 'side-chat-badge'].forEach(function (id) {
        var el = document.getElementById(id);
        if (!el) return;
        if (n > 0) {
          el.textContent = n;
          el.style.display = '';
        } else {
          el.style.display = 'none';
        }
      });
    };
    if (typeof forcedCount === 'number') {
      apply(forcedCount);
      return;
    }
    fetch('/api/chat/unread')
      .then(function (r) { return r.json(); })
      .then(function (d) { if (d && typeof d.unread === 'number') apply(d.unread); })
      .catch(function () {});
  }

  function createChatController(rootEl, opts) {
    opts = opts || {};
    var state = {
      cid: opts.conversationId || null,
      iid: opts.incidentId || null,
      currentUserId: null,
      isClosed: false,
      canClose: false,
      lastId: 0,
      replyTo: null,
      pollTimer: null,
      searchTerm: '',
      messagesById: {}
    };

    function stopPoll() {
      if (state.pollTimer) {
        clearInterval(state.pollTimer);
        state.pollTimer = null;
      }
    }

    function startPoll() {
      stopPoll();
      if (!state.cid) return;
      state.pollTimer = setInterval(pollNew, 3000);
    }

    function postJson(url, payload) {
      return fetch(url, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload || {})
      }).then(function (r) {
        return r.json().then(function (d) {
          if (!r.ok) throw new Error((d && d.error) || 'Request failed');
          return d;
        });
      });
    }

    function renderStartPrompt(info) {
      stopPoll();
      var title = info && info.incident ? ('Incident #' + info.incident.incident_id) : 'this incident';
      rootEl.innerHTML =
        '<div class="text-center py-4">' +
        '<p class="text-muted mb-2">No discussion thread started yet for ' + esc(title) + '.</p>' +
        '<button type="button" class="btn btn-primary btn-sm" id="chat-start-btn">Start Incident Chat</button>' +
        '</div>';
      rootEl.querySelector('#chat-start-btn').onclick = function () {
        postJson('/api/chat/incident/' + state.iid + '/start', {})
          .then(function (d) { openConversation(d.conversation_id); })
          .catch(function (err) { showError(err.message); });
      };
    }

    function renderJoinPrompt(conv) {
      stopPoll();
      rootEl.innerHTML =
        '<div class="text-center py-4">' +
        '<p class="mb-1 fw-semibold">' + esc(conv.title) + '</p>' +
        '<p class="text-muted small mb-3">Members can only view messages after joining this conversation.</p>' +
        '<button type="button" class="btn btn-dark btn-sm" id="chat-join-btn">Join Chat</button>' +
        '</div>';
      rootEl.querySelector('#chat-join-btn').onclick = function () {
        postJson('/api/chat/' + conv.conversation_id + '/join', {})
          .then(function () { openConversation(conv.conversation_id); })
          .catch(function (err) { showError(err.message); });
      };
    }

    function showError(msg) {
      var box = rootEl.querySelector('.chat-err');
      if (!box) {
        alert(msg);
        return;
      }
      box.textContent = msg;
      box.style.display = msg ? '' : 'none';
    }

    function renderShell(data) {
      var conv = data.conversation;
      state.cid = conv.conversation_id;
      state.currentUserId = data.current_user_id;
      state.isClosed = !!conv.is_closed;
      state.canClose = !!data.can_close;

      var memberBadges = (data.members || []).map(function (m) {
        return '<span class="badge text-bg-light border me-1">' + esc(m.full_name) +
               ' <small class="text-muted">(' + esc(m.role) + ')</small></span>';
      }).join('');

      var userOpts = (data.available_users || []).map(function (u) {
        return '<option value="' + u.user_id + '">' + esc(u.full_name) + ' (' + esc(u.role) + ')</option>';
      }).join('');

      var addMemberHtml = data.available_users && data.available_users.length
        ? '<div class="d-flex gap-1 align-items-center">' +
          '<select class="form-select form-select-sm chat-add-sel" style="max-width:210px">' +
          '<option value="">+ Add user...</option>' + userOpts + '</select>' +
          '<button type="button" class="btn btn-sm btn-outline-secondary chat-add-btn">Add</button></div>'
        : '<div class="d-flex gap-1 align-items-center">' +
          '<input type="number" min="1" class="form-control form-control-sm chat-add-uid" placeholder="User ID" style="width:95px">' +
          '<button type="button" class="btn btn-sm btn-outline-secondary chat-add-uid-btn">Add ID</button></div>';

      rootEl.innerHTML =
        '<div class="d-flex justify-content-between align-items-center flex-wrap gap-2 pb-2 mb-2 border-bottom">' +
          '<div>' +
            '<span class="fw-semibold">' + esc(conv.title) + '</span> ' +
            '<span class="badge ms-1 chat-status-badge ' + (state.isClosed ? 'bg-danger' : 'bg-success') + '">' +
              (state.isClosed ? 'Closed' : 'Open') + '</span>' +
            '<div class="small mt-1 chat-members-bar">Members: ' + memberBadges + '</div>' +
          '</div>' +
          '<div class="d-flex flex-wrap gap-2 align-items-center">' +
            '<input type="search" class="form-control form-control-sm chat-search" placeholder="Search messages..." style="width:170px" value="' + esc(state.searchTerm) + '">' +
            addMemberHtml +
            (state.canClose
              ? '<button type="button" class="btn btn-sm ' + (state.isClosed ? 'btn-outline-success' : 'btn-outline-danger') + ' chat-close-btn">' +
                (state.isClosed ? 'Reopen chat' : 'Close chat') + '</button>'
              : '') +
          '</div>' +
        '</div>' +
        '<div class="alert alert-danger py-1 px-2 small chat-err mb-2" style="display:none"></div>' +
        '<div class="chat-messages p-2 mb-2 border rounded" style="height:330px;overflow-y:auto;background:#f8fafc"></div>' +
        '<div class="chat-reply-bar alert alert-info py-1 px-2 small d-flex justify-content-between align-items-center mb-2" style="display:none!important">' +
          '<span class="chat-reply-text"></span>' +
          '<button type="button" class="btn-close btn-sm chat-reply-clear" aria-label="Cancel reply"></button>' +
        '</div>' +
        '<form class="chat-form d-flex gap-2">' +
          '<input type="text" class="form-control form-control-sm chat-input" placeholder="' +
            (state.isClosed ? 'Conversation is closed' : 'Type a plain-text message...') + '" ' +
            (state.isClosed ? 'disabled' : '') + ' autocomplete="off">' +
          '<button type="submit" class="btn btn-primary btn-sm px-3 chat-send-btn" ' + (state.isClosed ? 'disabled' : '') + '>Send</button>' +
        '</form>' +
        '<div class="d-flex justify-content-between align-items-center mt-1">' +
          '<small class="text-muted">Auto-updates every 3s &middot; Stored as plain text so search works.</small>' +
          '<small class="text-muted"><a href="/incident/' + conv.incident_id + '">Incident #' + conv.incident_id + '</a></small>' +
        '</div>';

      wireEvents();
      renderMessages(data.messages || [], true);
      refreshTopBadge(data.unread_total);
      startPoll();
    }

    function wireEvents() {
      var form = rootEl.querySelector('.chat-form');
      form.onsubmit = function (e) {
        e.preventDefault();
        sendMessage();
      };

      var searchEl = rootEl.querySelector('.chat-search');
      var searchTimer = null;
      searchEl.oninput = function () {
        clearTimeout(searchTimer);
        state.searchTerm = searchEl.value.trim();
        searchTimer = setTimeout(function () {
          loadThread(true);
        }, 250);
      };

      var clearReply = rootEl.querySelector('.chat-reply-clear');
      clearReply.onclick = function () { setReply(null); };

      var closeBtn = rootEl.querySelector('.chat-close-btn');
      if (closeBtn) {
        closeBtn.onclick = function () {
          postJson('/api/chat/' + state.cid + '/close', { is_closed: !state.isClosed })
            .then(function (res) {
              updateClosedState(res.is_closed);
            })
            .catch(function (err) { showError(err.message); });
        };
      }

      var addBtn = rootEl.querySelector('.chat-add-btn');
      if (addBtn) {
        addBtn.onclick = function () {
          var sel = rootEl.querySelector('.chat-add-sel');
          if (!sel || !sel.value) return;
          postJson('/api/chat/' + state.cid + '/members', { user_id: Number(sel.value) })
            .then(function () { openConversation(state.cid); })
            .catch(function (err) { showError(err.message); });
        };
      }

      var addUidBtn = rootEl.querySelector('.chat-add-uid-btn');
      if (addUidBtn) {
        addUidBtn.onclick = function () {
          var inp = rootEl.querySelector('.chat-add-uid');
          if (!inp || !inp.value) return;
          postJson('/api/chat/' + state.cid + '/members', { user_id: Number(inp.value) })
            .then(function () { openConversation(state.cid); })
            .catch(function (err) { showError(err.message); });
        };
      }
    }

    function updateClosedState(closed) {
      state.isClosed = !!closed;
      var badge = rootEl.querySelector('.chat-status-badge');
      var inp = rootEl.querySelector('.chat-input');
      var sendBtn = rootEl.querySelector('.chat-send-btn');
      var closeBtn = rootEl.querySelector('.chat-close-btn');
      if (badge) {
        badge.className = 'badge ms-1 chat-status-badge ' + (state.isClosed ? 'bg-danger' : 'bg-success');
        badge.textContent = state.isClosed ? 'Closed' : 'Open';
      }
      if (inp) {
        inp.disabled = state.isClosed;
        inp.placeholder = state.isClosed ? 'Conversation is closed' : 'Type a plain-text message...';
      }
      if (sendBtn) sendBtn.disabled = state.isClosed;
      if (closeBtn) {
        closeBtn.className = 'btn btn-sm ' + (state.isClosed ? 'btn-outline-success' : 'btn-outline-danger') + ' chat-close-btn';
        closeBtn.textContent = state.isClosed ? 'Reopen chat' : 'Close chat';
      }
    }

    function setReply(msg) {
      state.replyTo = msg || null;
      var bar = rootEl.querySelector('.chat-reply-bar');
      var txt = rootEl.querySelector('.chat-reply-text');
      if (!bar || !txt) return;
      if (msg) {
        txt.innerHTML = 'Replying to <strong>' + esc(msg.sender_name) + '</strong>: "' + esc(msg.body.slice(0, 70)) + '"';
        bar.style.setProperty('display', 'flex', 'important');
        var inp = rootEl.querySelector('.chat-input');
        if (inp) inp.focus();
      } else {
        bar.style.setProperty('display', 'none', 'important');
      }
    }

    function bubbleHtml(m) {
      var mine = Number(m.sender_id) === Number(state.currentUserId);
      var indent = Math.min(Number(m.depth || 0), 3) * 14;
      var replyBox = m.reply_to_id
        ? '<div class="small px-2 py-1 mb-1 rounded" style="background:rgba(15,27,45,.07);border-left:3px solid #1f8a8a">' +
            '<strong>' + esc(m.reply_sender_name || 'Reply') + ':</strong> ' + esc(m.reply_body || '') +
          '</div>'
        : '';

      var wrapAlign = mine ? 'justify-content-end' : 'justify-content-start';
      var bubbleStyle = mine
        ? 'background:#fff4ec;border:1px solid #ffb382;max-width:78%;'
        : 'background:#ffffff;border:1px solid #d9dfe7;max-width:78%;';

      return '<div class="d-flex ' + wrapAlign + ' mb-2 chat-msg-row" data-mid="' + m.message_id + '" style="padding-left:' + indent + 'px">' +
        '<div class="rounded-3 px-3 py-2 shadow-sm" style="' + bubbleStyle + '">' +
          '<div class="d-flex justify-content-between align-items-center gap-3 mb-1">' +
            '<span class="small fw-semibold">' + esc(m.sender_name) + ' <span class="badge text-bg-light border" style="font-size:.68rem">' + esc(m.sender_role) + '</span></span>' +
            '<span class="text-muted" style="font-size:.72rem">' + esc(fmtTime(m.sent_at)) + '</span>' +
          '</div>' +
          replyBox +
          '<div style="white-space:pre-wrap;word-break:break-word">' + esc(m.body) + '</div>' +
          '<div class="mt-1 d-flex gap-2 justify-content-end">' +
            '<button type="button" class="btn btn-link btn-sm p-0 text-decoration-none chat-reply-btn" data-mid="' + m.message_id + '" style="font-size:.75rem">Reply</button>' +
            (mine ? '<button type="button" class="btn btn-link btn-sm p-0 text-danger text-decoration-none chat-del-btn" data-mid="' + m.message_id + '" style="font-size:.75rem">Delete</button>' : '') +
          '</div>' +
        '</div>' +
      '</div>';
    }

    function renderMessages(msgs, replace) {
      var box = rootEl.querySelector('.chat-messages');
      if (!box) return;
      if (replace) {
        box.innerHTML = '';
        state.messagesById = {};
        state.lastId = 0;
      }
      if (replace && !msgs.length) {
        box.innerHTML = '<div class="text-muted text-center small py-4 chat-empty">No messages yet. Say hello!</div>';
        return;
      }
      var empty = box.querySelector('.chat-empty');
      if (empty && msgs.length) empty.remove();

      msgs.forEach(function (m) {
        if (state.messagesById[m.message_id]) return;
        state.messagesById[m.message_id] = m;
        if (m.message_id > state.lastId) state.lastId = m.message_id;
        box.insertAdjacentHTML('beforeend', bubbleHtml(m));
      });

      box.querySelectorAll('.chat-reply-btn').forEach(function (btn) {
        btn.onclick = function () {
          setReply(state.messagesById[Number(btn.dataset.mid)]);
        };
      });
      box.querySelectorAll('.chat-del-btn').forEach(function (btn) {
        btn.onclick = function () {
          var mid = Number(btn.dataset.mid);
          postJson('/api/chat/message/' + mid + '/delete', {})
            .then(function () {
              var row = box.querySelector('.chat-msg-row[data-mid="' + mid + '"]');
              if (row) row.remove();
            })
            .catch(function (err) { showError(err.message); });
        };
      });

      if (msgs.length) box.scrollTop = box.scrollHeight;
    }

    function sendMessage() {
      var inp = rootEl.querySelector('.chat-input');
      if (!inp) return;
      var body = inp.value.trim();
      if (!body) return;
      showError('');
      postJson('/api/chat/' + state.cid + '/send', {
        body: body,
        reply_to_id: state.replyTo ? state.replyTo.message_id : null
      })
        .then(function (d) {
          inp.value = '';
          setReply(null);
          if (d && d.message) renderMessages([d.message], false);
          if (typeof opts.onActivity === 'function') opts.onActivity();
        })
        .catch(function (err) {
          showError(err.message);
        });
    }

    function loadThread(replace) {
      if (!state.cid) return;
      var qs = new URLSearchParams({ page: 1, page_size: 100 });
      if (state.searchTerm) qs.set('search', state.searchTerm);
      fetch('/api/chat/' + state.cid + '/thread?' + qs.toString())
        .then(function (r) { return r.json(); })
        .then(function (d) {
          if (d.error) { showError(d.error); return; }
          if (replace && !rootEl.querySelector('.chat-messages')) {
            renderShell(d);
          } else {
            renderMessages(d.messages || [], true);
            refreshTopBadge(d.unread_total);
          }
          if (typeof opts.onRead === 'function') opts.onRead(state.cid, d.unread_total);
        })
        .catch(function () {});
    }

    function pollNew() {
      if (!state.cid || state.searchTerm) return;
      fetch('/api/chat/' + state.cid + '/new?after_id=' + state.lastId)
        .then(function (r) { return r.json(); })
        .then(function (d) {
          if (!d || d.error) return;
          if (typeof d.is_closed === 'boolean' && d.is_closed !== state.isClosed) {
            updateClosedState(d.is_closed);
          }
          if (d.messages && d.messages.length) {
            renderMessages(d.messages, false);
            if (typeof opts.onActivity === 'function') opts.onActivity();
          }
          if (typeof d.unread_total === 'number') {
            refreshTopBadge(d.unread_total);
          }
        })
        .catch(function () {});
    }

    function openConversation(cid) {
      state.cid = cid;
      state.searchTerm = '';
      fetch('/api/chat/' + cid + '/thread?page=1&page_size=100')
        .then(function (r) { return r.json(); })
        .then(function (d) {
          if (d.error) { showError(d.error); return; }
          renderShell(d);
          if (typeof opts.onRead === 'function') opts.onRead(cid, d.unread_total);
        })
        .catch(function (err) { showError(err.message); });
    }

    function initIncident(iid) {
      state.iid = iid;
      fetch('/api/chat/incident/' + iid)
        .then(function (r) { return r.json(); })
        .then(function (d) {
          if (d.ready === false) {
            rootEl.innerHTML = '<div class="text-muted small py-2">Chat tables not installed yet. Run <code>objects_a_A15_chat.sql</code> to enable Incident Chat.</div>';
            return;
          }
          if (d.error) {
            rootEl.innerHTML = '<div class="text-danger small py-2">' + esc(d.error) + '</div>';
            return;
          }
          if (!d.exists) {
            renderStartPrompt(d);
            return;
          }
          if (!d.is_member) {
            renderJoinPrompt(d.conversation);
            return;
          }
          openConversation(d.conversation.conversation_id);
        })
        .catch(function () {});
    }

    return {
      openConversation: openConversation,
      initIncident: initIncident,
      stop: stopPoll
    };
  }

  window.BlackBoxChat = {
    create: createChatController,
    refreshTopBadge: refreshTopBadge
  };
})(window);
