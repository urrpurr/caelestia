#include "sessionmanager.hpp"

#include <qdbusconnection.h>
#include <qdbusextratypes.h>
#include <qdbuserror.h>
#include <qdbusmessage.h>
#include <qdbuspendingcall.h>
#include <qdbuspendingreply.h>
#include <qdbusreply.h>
#include <qloggingcategory.h>

#include "core/toaster.hpp"
#include "util/i18n.hpp"

namespace {

Q_LOGGING_CATEGORY(lcSessionManager, "caelestia.services.sessionmanager", QtInfoMsg)

} // namespace

namespace caelestia::shell::services {

using Qt::StringLiterals::operator""_L1;
using Qt::StringLiterals::operator""_s;
using util::i18n::mark;

namespace {

constexpr auto k_loginService = "org.freedesktop.login1"_L1;
constexpr auto k_loginPath = "/org/freedesktop/login1"_L1;
constexpr auto k_loginIface = "org.freedesktop.login1.Manager"_L1;
constexpr auto k_sessionIface = "org.freedesktop.login1.Session"_L1;

} // namespace

SessionManager::SessionManager(QObject* parent)
    : QObject(parent) {
    QObject::connect(this, &SessionManager::lockRequested, this, [this] {
        setLocked(true);
    });
    QObject::connect(this, &SessionManager::unlockRequested, this, [this] {
        setLocked(false);
    });

    auto bus = getSystemBus();
    if (!bus)
        return;

    bool ok = bus->connect(
        k_loginService, k_loginPath, k_loginIface, u"PrepareForSleep"_s, this, SLOT(handlePrepareForSleep(bool)));
    if (!ok)
        qCWarning(lcSessionManager) << "Failed to connect to PrepareForSleep signal:" << bus->lastError().message();

    // fork: resolve OUR session by XDG_SESSION_ID (inherited from the compositor), never logind "auto".
    // From outside a session scope (the shell runs in a user-service cgroup under uwsm), "auto" falls back to
    // the user's logind "Display" session, and logind does NOT re-elect Display when uwsm SetType()s the tty1
    // session to wayland (systemd 262 session_set_type). With a text login on tty2 made BEFORE Hyprland
    // starts, "auto" = tty2's session and every `loginctl lock-session` for the desktop is ignored: no lock,
    // screens on all night (2026-12-14/15 incident). Do NOT revert to "auto".
    const auto sessionId = qEnvironmentVariable("XDG_SESSION_ID");
    auto sessionMsg = QDBusMessage::createMethodCall(k_loginService, k_loginPath, k_loginIface, u"GetSession"_s);
    sessionMsg.setArguments({ sessionId.isEmpty() ? u"auto"_s : sessionId });
    const QDBusReply<QDBusObjectPath> sessionReply = bus->call(sessionMsg);
    if (!sessionReply.isValid()) {
        qCWarning(lcSessionManager) << "Failed to get session path:" << sessionReply.error().message();
        return;
    }
    m_sessionPath = sessionReply.value().path();

    // A shell launched from a text VT (e.g. `caelestia shell -d` typed on tty2) inherits THAT session's id.
    // Say so loudly; relaunch through the compositor instead (see ~/.config/hypr/CLAUDE.md recovery ladder).
    auto typeMsg = QDBusMessage::createMethodCall(
        k_loginService, m_sessionPath, u"org.freedesktop.DBus.Properties"_s, u"Get"_s);
    typeMsg.setArguments({ k_sessionIface, u"Type"_s });
    const QDBusReply<QDBusVariant> typeReply = bus->call(typeMsg);
    const auto type = typeReply.isValid() ? typeReply.value().variant().toString() : QString();
    if (type == u"wayland"_s || type == u"x11"_s)
        qCInfo(lcSessionManager) << "Listening for logind Lock on" << m_sessionPath << "(type" << type << ")";
    else
        qCWarning(lcSessionManager) << "logind session" << m_sessionPath << "is type" << type
                                    << "- not the graphical session; lock requests for the desktop will be missed."
                                    << "Relaunch the shell via the compositor (hyprctl dispatch exec).";

    ok = bus->connect(k_loginService, m_sessionPath, k_sessionIface, u"Lock"_s, this, SLOT(handleLockRequested()));
    if (!ok)
        qCWarning(lcSessionManager) << "Failed to connect to Lock signal:" << bus->lastError().message();

    ok = bus->connect(k_loginService, m_sessionPath, k_sessionIface, u"Unlock"_s, this, SLOT(handleUnlockRequested()));
    if (!ok)
        qCWarning(lcSessionManager) << "Failed to connect to Unlock signal:" << bus->lastError().message();
}

bool SessionManager::locked() const {
    return m_locked;
}

void SessionManager::setLocked(bool locked) {
    if (m_locked == locked)
        return;

    m_locked = locked;
    emit lockedChanged();
}

bool SessionManager::exec(const QStringList& command) {
    if (command.isEmpty()) {
        return false;
    }

    static const QHash<QString, void (SessionManager::*)()> k_cmds = {
        { u"logout"_s, &SessionManager::logout },
        { u"suspend"_s, &SessionManager::suspend },
        { u"suspendthenhibernate"_s, &SessionManager::suspendThenHibernate },
        { u"hibernate"_s, &SessionManager::hibernate },
        { u"poweroff"_s, &SessionManager::poweroff },
        { u"reboot"_s, &SessionManager::reboot },
    };

    auto cmd = command.first();
    // Alias systemctl and loginctl to raw dbus calls (only match exact command)
    if ((cmd == u"systemctl" || cmd == u"loginctl") && command.size() == 2)
        cmd = command.at(1);
    if (cmd == u"loginctl" && command.size() == 3 && command.at(1) == u"terminate-user" && command.at(2).isEmpty())
        cmd = u"logout"_s; // Manual alias `loginctl terminate-user ''` -> logout

    // Normalise command
    cmd = cmd.remove(u'-').remove(u'_').toLower();

    const auto methodPtr = k_cmds.value(cmd, nullptr);
    if (methodPtr) {
        (this->*methodPtr)();
        return true;
    }

    return false;
}

void SessionManager::logout() {
    callSession(u"Terminate"_s);
}

void SessionManager::suspend() {
    callManager(u"Suspend"_s);
}

void SessionManager::suspendThenHibernate() {
    if (queryHibernateAvailable()) {
        callManager(u"SuspendThenHibernate"_s);
    } else {
        // Fall back to suspend when no hibernate
        qCInfo(lcSessionManager) << "SuspendThenHibernate unavailable, falling back to suspend";
        callManager(u"Suspend"_s);
    }
}

void SessionManager::hibernate() {
    if (queryHibernateAvailable()) {
        callManager(u"Hibernate"_s);
    } else {
        qCWarning(lcSessionManager) << "Hibernate unavailable, ignoring hibernate request";

        Toaster::instance()->toast(mark(u"Hibernate failed"_s), mark(u"Enable hibernation to use this feature."_s),
            u"warning"_s, Toast::Type::Warning);
    }
}

void SessionManager::poweroff() {
    callManager(u"PowerOff"_s);
}

void SessionManager::reboot() {
    callManager(u"Reboot"_s);
}

std::optional<QDBusConnection> SessionManager::getSystemBus() {
    auto bus = QDBusConnection::systemBus();
    if (!bus.isConnected()) {
        qCWarning(lcSessionManager) << "Failed to connect to system bus:" << bus.lastError().message();
        return std::nullopt;
    }
    return bus;
}

bool SessionManager::queryHibernateAvailable() {
    auto bus = getSystemBus();
    if (!bus)
        return false;

    const auto hibernateMsg =
        QDBusMessage::createMethodCall(k_loginService, k_loginPath, k_loginIface, u"CanHibernate"_s);
    const QDBusReply<QString> hibernateReply = bus->call(hibernateMsg);
    if (!hibernateReply.isValid()) {
        qCWarning(lcSessionManager) << "Failed to query hibernate support:" << hibernateReply.error().message();
    } else {
        const auto state = hibernateReply.value();
        return state == u"yes" || state == u"challenge";
    }

    return false;
}

void SessionManager::call(const QString& path, const QString& iface, const QString& method, const QVariantList& args) {
    auto bus = getSystemBus();
    if (!bus)
        return;

    auto msg = QDBusMessage::createMethodCall(k_loginService, path, iface, method);
    msg.setArguments(args);

    const auto* watcher = new QDBusPendingCallWatcher(bus->asyncCall(msg), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [method](QDBusPendingCallWatcher* self) {
        const QDBusPendingReply<> reply = *self;
        if (reply.isError())
            qCWarning(lcSessionManager) << "Call to" << method << "failed:" << reply.error().message();
        self->deleteLater();
    });
    // NOLINTNEXTLINE(clang-analyzer-cplusplus.NewDeleteLeaks) watcher is parented and self-deletes
}

void SessionManager::callManager(const QString& method) {
    call(k_loginPath, k_loginIface, method, { /* interactive = */ true });
}

void SessionManager::callSession(const QString& method) {
    if (m_sessionPath.isEmpty()) {
        qCWarning(lcSessionManager) << "Cannot call" << method << "- no session path";
        return;
    }

    call(m_sessionPath, k_sessionIface, method);
}

void SessionManager::handlePrepareForSleep(bool sleep) {
    if (sleep) {
        emit aboutToSleep();
    } else {
        emit resumed();
    }
}

void SessionManager::handleLockRequested() {
    emit lockRequested();
}

void SessionManager::handleUnlockRequested() {
    emit unlockRequested();
}

} // namespace caelestia::shell::services
