// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <QWidget>
class QTreeWidget;
class QLabel;
class QLineEdit;
class QSpinBox;
class QCheckBox;
class QPushButton;
namespace Fooyin::SideEffects {
class IntakeController;
class InboxWidget : public QWidget
{
    Q_OBJECT
public:
    explicit InboxWidget(IntakeController* intake, QWidget* parent = nullptr);
    void addFiles();
    void addFolder();
    void addUrl();
    void showSettings();
Q_SIGNALS:
    void showInLibrary(int trackId);

private:
    QString selectedId() const;
    void refresh();
    void showSelection();
    void preview(const QJsonObject& metadata);
    IntakeController* m_intake;
    QTreeWidget* m_jobs;
    QLabel *m_status, *m_detail;
    QWidget* m_review;
    QLineEdit *m_title, *m_artist, *m_album;
    QSpinBox* m_stream;
    QCheckBox* m_convert;
    QPushButton *m_retry, *m_cancel, *m_reveal, *m_show;
    QPushButton* m_cancelDiscovery;
};
} // namespace Fooyin::SideEffects
