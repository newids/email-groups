import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../domain/compose.dart';
import '../domain/mail_message.dart';
import 'mail_source.dart';

/// 실제 메일 계정 없이 화면을 개발·시험하기 위한 샘플 데이터 소스.
/// 같은 [seed]와 [now]를 주면 항상 같은 메일 목록을 만든다.
class FakeMailSource implements MailSource {
  FakeMailSource({
    this.messageCount = 3000,
    this.seed = 7,
    this.pageSize = 500,
    DateTime? now,
  }) : _now = now ?? DateTime.now();

  final int messageCount;
  final int seed;
  final int pageSize;
  final DateTime _now;

  List<MailMessage>? _cache;

  /// 동작을 적용한 결과. 실제 서버처럼 다시 받아도 유지된다.
  final Map<String, bool> _unread = {};
  final Set<String> _removedIds = {};

  @override
  String get accountId => 'fake';

  @override
  String get accountLabel => '샘플 데이터';

  List<MailMessage> get _all => _cache ??= _generate();

  @override
  Future<MailPage> listMessages({
    required DateTime since,
    String? pageToken,
  }) async {
    final matching = [
      for (final m in _all)
        if (!m.receivedAt.isBefore(since) && !_removedIds.contains(m.id))
          switch (_unread[m.id]) {
            null => m,
            final unread => _withUnread(m, unread),
          },
    ];
    final start = pageToken == null ? 0 : int.parse(pageToken);
    final end = min(start + pageSize, matching.length);
    final isLast = end >= matching.length;
    return MailPage(
      messages: matching.sublist(start, end),
      nextPageToken: isLast ? null : '$end',
      cursor: isLast ? 'fake-1' : null,
    );
  }

  @override
  Future<MailDelta> listChanges(String cursor) async =>
      MailDelta(upserted: const [], removedIds: const [], cursor: cursor);

  @override
  Future<MailBody> fetchBody(String messageId) async {
    final message = _all.firstWhere((m) => m.id == messageId);
    const note = '샘플 데이터라서 본문 전체는 제공하지 않습니다.';
    if (message.category != MailCategory.promotions) {
      return MailBody(text: '${message.snippet}\n\n($note)');
    }
    // 광고성 메일은 HTML 본문과 원격 이미지 차단을 확인할 수 있게 만든다.
    return MailBody(
      text: message.snippet,
      html:
          '<img src="https://images.example/banner.png" alt="배너">'
          '<p>${message.snippet}</p>'
          '<p><a href="https://www.example.com/">자세히 보기</a></p>'
          '<p><small>$note</small></p>',
    );
  }

  @override
  Uri? webUri(String threadId) => null;

  @override
  Future<void> applyAction(List<String> messageIds, MailAction action) async {
    switch (action) {
      case MailAction.markRead || MailAction.markUnread:
        _setUnread(messageIds, action == MailAction.markUnread);
      case MailAction.archive || MailAction.trash:
        _removedIds.addAll(messageIds);
    }
  }

  @override
  Future<void> undoAction(List<String> messageIds, MailAction action) async {
    switch (action) {
      case MailAction.markRead || MailAction.markUnread:
        _setUnread(messageIds, action == MailAction.markRead);
      case MailAction.archive || MailAction.trash:
        _removedIds.removeAll(messageIds);
    }
  }

  void _setUnread(List<String> ids, bool unread) {
    for (final id in ids) {
      _unread[id] = unread;
    }
  }

  @override
  Future<MailHeaders> fetchHeaders(String messageId) async => MailHeaders(
    messageId: '<$messageId@sample.example>',
    to: const [
      MailAddress('me@sample.example', '나'),
      MailAddress('team@sample.example', '프로젝트 팀'),
    ],
  );

  @override
  Future<Uint8List> fetchRaw(String messageId) async {
    final message = _all.firstWhere((m) => m.id == messageId);
    final body = await fetchBody(messageId);
    final headers = await fetchHeaders(messageId);
    return utf8.encode(
      buildMime(
        OutgoingMail(to: headers.to, subject: message.subject, text: body.text),
        from: MailAddress(message.senderEmail, message.senderName),
        date: message.receivedAt,
        html: body.html,
      ),
    );
  }

  @override
  bool get canSend => false;

  @override
  Future<void> send(OutgoingMail mail) async =>
      throw StateError('샘플 데이터에서는 메일을 보낼 수 없습니다.');

  @override
  Future<void> close() async {}

  static MailMessage _withUnread(MailMessage m, bool unread) => MailMessage(
    id: m.id,
    threadId: m.threadId,
    senderEmail: m.senderEmail,
    senderName: m.senderName,
    subject: m.subject,
    snippet: m.snippet,
    receivedAt: m.receivedAt,
    isUnread: unread,
    inInbox: m.inInbox,
    hasAttachment: m.hasAttachment,
    category: m.category,
  );

  List<MailMessage> _generate() {
    final random = Random(seed);
    final totalWeight = _senders.fold<int>(0, (sum, s) => sum + s.weight);
    const windowMinutes = 365 * 24 * 60;
    final result = <MailMessage>[];

    for (var i = 0; i < messageCount; i++) {
      var pick = random.nextInt(totalWeight);
      final sender = _senders.firstWhere((s) {
        pick -= s.weight;
        return pick < 0;
      });

      // 최근일수록 메일이 많도록 치우친 분포를 쓴다.
      final minutesAgo = (pow(random.nextDouble(), 1.4) * windowMinutes)
          .round();
      final receivedAt = _now.subtract(Duration(minutes: minutesAgo));
      final ageDays = minutesAgo / (24 * 60);
      final template = sender.subjects[random.nextInt(sender.subjects.length)];
      final subject = template
          .replaceAll('{n}', '${100 + random.nextInt(900)}')
          .replaceAll('{m}', '${receivedAt.month}');

      result.add(
        MailMessage(
          id: 'fake-$i',
          threadId: 'fake-thread-$i',
          senderEmail: sender.email,
          senderName: sender.name,
          subject: subject,
          snippet: sender.snippets[random.nextInt(sender.snippets.length)],
          receivedAt: receivedAt,
          isUnread: random.nextDouble() < (ageDays < 3 ? 0.5 : 0.12),
          inInbox: true,
          hasAttachment: random.nextDouble() < sender.attachmentRate,
          category: sender.category,
        ),
      );
    }

    result.sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    return result;
  }
}

class _FakeSender {
  const _FakeSender(
    this.name,
    this.email,
    this.weight,
    this.category,
    this.subjects,
    this.snippets, {
    this.attachmentRate = 0.0,
  });

  final String name;
  final String email;
  final int weight;
  final MailCategory category;
  final List<String> subjects;
  final List<String> snippets;
  final double attachmentRate;
}

// 모두 지어낸 발신자이며 주소는 예약된 .example 도메인을 쓴다.
const _senders = <_FakeSender>[
  _FakeSender(
    '코드허브',
    'notifications@codehub.example',
    26,
    MailCategory.updates,
    [
      '[web-app] PR #{n} 리뷰 요청',
      '[web-app] 이슈 #{n}에 새 댓글',
      '[mobile] 빌드 실패: main 브랜치',
      '[mobile] PR #{n} 병합됨',
      '[infra] 보안 알림 {n}건',
    ],
    [
      '변경 사항을 확인하고 리뷰를 남겨 주세요.',
      '새 댓글이 달렸습니다. 스레드에서 확인하세요.',
      '워크플로 실행 결과를 확인하세요.',
    ],
  ),
  _FakeSender(
    '주간 개발 소식',
    'newsletter@devweekly.example',
    5,
    MailCategory.promotions,
    ['주간 개발 소식 {n}호', '이번 주에 많이 읽힌 글 10편'],
    ['이번 주에는 상태 관리 라이브러리 비교 글과 데이터베이스 인덱스 글을 골랐습니다.'],
  ),
  _FakeSender(
    '새벽마켓',
    'order@dawnmarket.example',
    12,
    MailCategory.updates,
    [
      '주문하신 상품의 배송이 시작되었습니다',
      '주문이 접수되었습니다 (주문번호 {n})',
      '배송이 완료되었습니다',
      '이번 주 할인 상품 안내',
    ],
    ['주문 내역과 배송 조회는 앱에서 확인하실 수 있습니다.', '문 앞에 배송을 완료했습니다.'],
  ),
  _FakeSender(
    '한울카드',
    'notice@hanulcard.example',
    6,
    MailCategory.updates,
    ['{m}월 이용대금 명세서', '해외 결제 승인 안내', '포인트 소멸 예정 안내'],
    ['명세서는 첨부 파일로 확인하실 수 있습니다.', '본인이 결제하지 않았다면 고객센터로 연락해 주세요.'],
    attachmentRate: 0.4,
  ),
  _FakeSender(
    '여행가자',
    'deals@tripgo.example',
    10,
    MailCategory.promotions,
    ['제주 항공권 특가 안내', '주말 숙소 할인 쿠폰이 도착했습니다', '겨울 여행지 추천 5곳', '회원 등급 변경 안내'],
    ['쿠폰은 발급일로부터 7일 동안 쓸 수 있습니다.', '인기 여행지의 숙소 가격을 모아 봤습니다.'],
  ),
  _FakeSender(
    '클라우드콘솔',
    'billing@cloudconsole.example',
    4,
    MailCategory.updates,
    ['{m}월 청구서가 발행되었습니다', '예산 알림: 사용량이 80%에 도달했습니다', '결제 수단 확인 요청'],
    ['청구 내역은 콘솔의 결제 메뉴에서 확인할 수 있습니다.'],
    attachmentRate: 0.5,
  ),
  _FakeSender(
    '모임달력',
    'calendar@meetcal.example',
    9,
    MailCategory.updates,
    ['초대: 주간 회의', '일정 변경: 디자인 리뷰', '알림: 내일 오전 10시 면담', '수락됨: 분기 계획 회의'],
    ['일정에 참석할지 응답해 주세요.', '일정 시간이 변경되었습니다.'],
  ),
  _FakeSender(
    '스트림플러스',
    'info@streamplus.example',
    5,
    MailCategory.promotions,
    ['이번 주 새로 올라온 작품', '보던 작품의 새 시즌이 공개되었습니다', '결제 영수증'],
    ['보관함에 담아 둔 작품의 새 회차가 올라왔습니다.'],
  ),
  _FakeSender(
    '잡스퀘어',
    'jobs@jobsquare.example',
    8,
    MailCategory.promotions,
    ['회원님에게 맞는 채용 공고 {n}건', '지원하신 공고의 진행 상태가 바뀌었습니다', '이력서 열람 알림'],
    ['관심 직무로 설정한 분야의 새 공고입니다.'],
  ),
  _FakeSender(
    '동네소식',
    'digest@townnews.example',
    7,
    MailCategory.social,
    ['우리 동네 새 글 {n}개', '이웃이 회원님의 글에 댓글을 남겼습니다', '이번 주 동네 모임'],
    ['근처에서 올라온 글을 모았습니다.'],
  ),
  _FakeSender(
    '책방 오늘',
    'news@todaybooks.example',
    4,
    MailCategory.promotions,
    ['이달의 새 책', '예약하신 책이 입고되었습니다', '독서 모임 신청 안내'],
    ['이번 달에 들어온 책을 소개합니다.'],
  ),
  _FakeSender(
    '빠른택배',
    'noreply@quickparcel.example',
    8,
    MailCategory.updates,
    ['택배가 오늘 도착할 예정입니다', '택배를 문 앞에 두었습니다', '부재로 배송하지 못했습니다'],
    ['운송장 번호로 배송 상태를 조회할 수 있습니다.'],
  ),
  _FakeSender(
    '푸른아파트 관리사무소',
    'office@pureun-apt.example',
    2,
    MailCategory.primary,
    ['{m}월 관리비 고지서', '엘리베이터 정기 점검 안내', '주차장 물청소 일정 안내'],
    ['자세한 내용은 첨부한 안내문을 확인해 주세요.'],
    attachmentRate: 0.8,
  ),
  _FakeSender(
    'Design Notes',
    'hello@designnotes.example',
    4,
    MailCategory.promotions,
    ['Design Notes #{n}', 'What we learned from 50 user interviews'],
    ['A short read on spacing, type scale, and why defaults matter.'],
  ),
  _FakeSender(
    'Cloud Status',
    'status@cloudstatus.example',
    5,
    MailCategory.updates,
    [
      '[Resolved] Elevated error rates',
      '[Investigating] API latency',
      'Scheduled maintenance notice',
    ],
    ['We are monitoring the fix and will post an update.'],
  ),
  _FakeSender(
    '김서연',
    'seoyeon.kim@mail.example',
    6,
    MailCategory.primary,
    ['회의 자료 공유드립니다', 'Re: 다음 주 일정', '검토 부탁드립니다', '점심 약속 관련'],
    ['안녕하세요, 말씀하신 자료 첨부합니다.', '확인했습니다. 수요일 오후가 좋겠습니다.'],
    attachmentRate: 0.35,
  ),
  _FakeSender(
    '박준호',
    'junho.park@mail.example',
    5,
    MailCategory.primary,
    ['견적서 보내드립니다', 'Re: Re: 계약서 초안', '출장 일정 확인'],
    ['수정한 부분은 노란색으로 표시해 두었습니다.', '일정 확인 후 회신 부탁드립니다.'],
    attachmentRate: 0.5,
  ),
  _FakeSender(
    '이민지',
    'minji.lee@mail.example',
    4,
    MailCategory.primary,
    ['사진 보내요', '주말 모임 장소', 'Re: 생일 선물'],
    ['지난번에 찍은 사진이에요.', '장소는 지난번 그곳으로 할까요?'],
    attachmentRate: 0.3,
  ),
  _FakeSender(
    '최현우',
    'hyunwoo.choi@work.example',
    4,
    MailCategory.primary,
    ['[공유] 3분기 실적 정리', '배포 일정 조정 건', 'Re: 코드 리뷰 요청'],
    ['첨부한 문서의 2쪽을 봐 주세요.', '금요일 배포는 다음 주로 미루겠습니다.'],
    attachmentRate: 0.4,
  ),
  _FakeSender(
    '정다은',
    'daeun.jung@work.example',
    3,
    MailCategory.primary,
    ['휴가 일정 공유', '신규 입사자 안내', 'Re: 회의실 예약'],
    ['다음 주 월요일부터 수요일까지 자리를 비웁니다.'],
  ),
  _FakeSender(
    'Alex Morgan',
    'alex.morgan@partner.example',
    3,
    MailCategory.primary,
    ['Re: Proposal draft', 'Quick question about the API', 'Meeting notes'],
    ['Thanks for the update. I left a few comments in the doc.'],
    attachmentRate: 0.2,
  ),
  _FakeSender(
    '시립도서관',
    'library@citylib.example',
    2,
    MailCategory.updates,
    ['대출 도서 반납 예정일 안내', '예약 도서가 도착했습니다'],
    ['반납 예정일이 3일 남았습니다.'],
  ),
];
