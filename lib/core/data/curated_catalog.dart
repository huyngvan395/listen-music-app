import '../models/ambient_sound.dart';
import '../models/playlist.dart';
import '../models/track.dart';

/// Kho nhạc tuyển chọn (Curated Catalog) đa thể loại Việt Nam & Quốc tế
/// sử dụng các URL MP3 công khai hoạt động thực tế để phát nhạc ngay khi chạy thử.
class CuratedCatalog {
  static const List<Track> tracks = [
    // ================= V-POP =================
    Track(
      id: 'vpop_1',
      title: 'Chạy Ngay Đi',
      artist: 'Sơn Tùng M-TP',
      album: 'M-TP Collection',
      coverUrl: 'https://picsum.photos/seed/sontung_cnd/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-1.mp3',
      duration: Duration(minutes: 4, seconds: 8),
      genre: MusicGenre.vPop,
      moods: [MoodType.workout, MoodType.happy],
      playCount: 15800000,
      isTrendingVn: true,
      isViralSocial: true,
      lrcLyrics: '''[00:02.00]Từng phút cứ thế trôi qua thật nhanh
[00:06.50]Ánh mắt ấy vẫn còn vương trên mi
[00:11.00]Đừng níu kéo nữa chi thêm sầu bi
[00:15.50]Chạy ngay đi trước khi mọi điều dần tồi tệ hơn
[00:21.00]Chạy ngay đi trước khi lòng này chẳng còn bình yên
[00:26.50]Không còn những giấc mơ êm đềm như ngày xưa
[00:32.00]Giờ chỉ còn lại đây những vết xước trong tim
[00:37.50]Bước qua màn đêm tìm lại ánh sáng riêng mình''',
    ),
    Track(
      id: 'vpop_2',
      title: 'Nơi Này Có Anh',
      artist: 'Sơn Tùng M-TP',
      album: 'Single 2017',
      coverUrl: 'https://picsum.photos/seed/noinaycoanh/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-2.mp3',
      duration: Duration(minutes: 4, seconds: 20),
      genre: MusicGenre.vPop,
      moods: [MoodType.happy],
      playCount: 14200000,
      isTrendingVn: true,
      lrcLyrics: '''[00:03.00]Em là ai từ đâu bước đến nơi đây dịu dàng chân phương
[00:08.50]Em là ai tựa như ánh nắng ban mai ngọt ngào trong sương
[00:14.00]Ngắm em thật lâu con tim anh yếu mềm
[00:19.00]Cầm tay anh dựa vai anh kề bên anh nơi này có anh
[00:25.00]Gió mang câu tình ca ngàn vì sao lấp lánh trên cao
[00:31.00]Chính em là món quà tuyệt vời nhất của thanh xuân''',
    ),
    Track(
      id: 'vpop_3',
      title: 'Cắt Đôi Nỗi Sầu',
      artist: 'Tăng Duy Tân',
      album: 'Bật Tình Yêu Lên',
      coverUrl: 'https://picsum.photos/seed/catdoinoisau/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-3.mp3',
      duration: Duration(minutes: 3, seconds: 25),
      genre: MusicGenre.vPop,
      moods: [MoodType.workout, MoodType.reflective],
      playCount: 12900000,
      isTrendingVn: true,
      isViralSocial: true,
      lrcLyrics: '''[00:02.50]Anh vừa cắt đôi nỗi sầu
[00:07.00]Anh cắt cả bóng hình em mang theo bên mình bấy lâu
[00:12.50]Nỗi đau đã cạn cơn mưa trong tim cũng đã tạnh rồi
[00:18.00]Để anh một mình bước tiếp trên con đường vắng''',
    ),
    Track(
      id: 'vpop_4',
      title: 'See Tình',
      artist: 'Hoàng Thùy Linh',
      album: 'LINK',
      coverUrl: 'https://picsum.photos/seed/seetinh/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-4.mp3',
      duration: Duration(minutes: 3, seconds: 10),
      genre: MusicGenre.vPop,
      moods: [MoodType.happy, MoodType.workout],
      playCount: 19500000,
      isTrendingVn: true,
      isViralSocial: true,
      lrcLyrics: '''[00:02.00]Tình tình tình tang tang tính tang
[00:06.00]Gặp nhau từ giây phút đầu tiên
[00:10.50]Ngỡ như đã quen từ bao kiếp nào
[00:15.00]Giây phút em gặp anh là em biết em see tình''',
    ),

    // ================= US-UK =================
    Track(
      id: 'usuk_1',
      title: 'Blinding Lights',
      artist: 'The Weeknd',
      album: 'After Hours',
      coverUrl: 'https://picsum.photos/seed/blindinglights/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-5.mp3',
      duration: Duration(minutes: 3, seconds: 22),
      genre: MusicGenre.usUk,
      moods: [MoodType.workout, MoodType.happy],
      playCount: 28000000,
      isTrendingGlobal: true,
      isViralSocial: true,
      lrcLyrics: '''[00:02.00]I been tryna call
[00:05.50]I been on my own for long enough
[00:10.00]Maybe you can show me how to love maybe
[00:15.00]I said ooh I am blinded by the lights
[00:20.50]No I cannot sleep until I feel your touch''',
    ),
    Track(
      id: 'usuk_2',
      title: 'Midnight City',
      artist: 'M83',
      album: 'Hurry Up, We Are Dreaming',
      coverUrl: 'https://picsum.photos/seed/midnightcity/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-6.mp3',
      duration: Duration(minutes: 4, seconds: 3),
      genre: MusicGenre.usUk,
      moods: [MoodType.reflective, MoodType.focus],
      playCount: 16400000,
      isTrendingGlobal: true,
      lrcLyrics: '''[00:03.00]Waiting in a car
[00:07.50]Waiting for a ride in the dark
[00:12.00]The night city grows
[00:16.50]Look and see her eyes they glow''',
    ),

    // ================= K-POP =================
    Track(
      id: 'kpop_1',
      title: 'Super Shy',
      artist: 'NewJeans',
      album: 'Get Up',
      coverUrl: 'https://picsum.photos/seed/supershy/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-7.mp3',
      duration: Duration(minutes: 2, seconds: 35),
      genre: MusicGenre.kPop,
      moods: [MoodType.happy, MoodType.workout],
      playCount: 22100000,
      isTrendingGlobal: true,
      isViralSocial: true,
      lrcLyrics: '''[00:02.00]I am super shy super shy
[00:06.00]But wait a minute while I make you mine make you mine
[00:11.00]Trembling now you are on my mind all the time
[00:16.00]I wanna tell you but I am super shy''',
    ),
    Track(
      id: 'kpop_2',
      title: 'Magnetic',
      artist: 'ILLIT',
      album: 'SUPER REAL ME',
      coverUrl: 'https://picsum.photos/seed/magnetic/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-8.mp3',
      duration: Duration(minutes: 2, seconds: 40),
      genre: MusicGenre.kPop,
      moods: [MoodType.happy],
      playCount: 17500000,
      isTrendingGlobal: true,
      isViralSocial: true,
      lrcLyrics: '''[00:02.00]Baby I am just trying to play it cool
[00:06.50]But I just cannot hide that I want you
[00:11.00]This time I want you you you like it is magnetic''',
    ),

    // ================= INDIE =================
    Track(
      id: 'indie_1',
      title: 'Lạ Lùng',
      artist: 'Vũ.',
      album: 'Vũ Trụ Song Song',
      coverUrl: 'https://picsum.photos/seed/lalung_vu/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-9.mp3',
      duration: Duration(minutes: 4, seconds: 21),
      genre: MusicGenre.indie,
      moods: [MoodType.reflective, MoodType.sleep],
      playCount: 11200000,
      isTrendingVn: true,
      lrcLyrics: '''[00:02.50]Kìa màn đêm hiu hắt mang tên em quay về trong ký ức
[00:08.00]Lại gần anh nghe gió đang thì thầm điều gì
[00:13.50]Lạ lùng em tới như cơn mưa rào giữa trưa hè oi ả
[00:19.00]Để rồi em đi chẳng nói một lời chia ly''',
    ),
    Track(
      id: 'indie_2',
      title: 'Có Hẹn Với Thanh Xuân',
      artist: 'MONSTAR',
      album: 'Over The Moon',
      coverUrl: 'https://picsum.photos/seed/cohenvoithanhxuan/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-10.mp3',
      duration: Duration(minutes: 3, seconds: 38),
      genre: MusicGenre.indie,
      moods: [MoodType.happy, MoodType.reflective],
      playCount: 9800000,
      lrcLyrics: '''[00:02.00]Ta đã có hẹn với thanh xuân một ngày nắng đẹp
[00:07.50]Cùng nhau đi qua những tháng năm rực rỡ nhất cuộc đời
[00:13.00]Dù mai sau có cách xa nhau muôn trùng
[00:18.50]Vẫn nhớ mãi nụ cười ngày hôm ấy''',
    ),

    // ================= BALLAD =================
    Track(
      id: 'ballad_1',
      title: 'Tháng Tư Là Lời Nói Dối Của Em',
      artist: 'Hà Anh Tuấn',
      album: 'Fragile',
      coverUrl: 'https://picsum.photos/seed/thangtu/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-11.mp3',
      duration: Duration(minutes: 5, seconds: 10),
      genre: MusicGenre.ballad,
      moods: [MoodType.reflective, MoodType.sleep],
      playCount: 13400000,
      lrcLyrics: '''[00:02.50]Mùa xuân có em như chưa bắt đầu
[00:08.00]Và cơn gió như khẽ lay hàng mi
[00:14.00]Tháng tư đôi khi thật mong manh để mình nói ra những câu chân tình
[00:20.00]Giá như tôi một lần tin em cô gái tôi thương''',
    ),
    Track(
      id: 'ballad_2',
      title: 'Nàng Thơ',
      artist: 'Hoàng Dũng',
      album: '25',
      coverUrl: 'https://picsum.photos/seed/nangtho/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-12.mp3',
      duration: Duration(minutes: 4, seconds: 14),
      genre: MusicGenre.ballad,
      moods: [MoodType.reflective],
      playCount: 14100000,
      isTrendingVn: true,
      lrcLyrics: '''[00:02.00]Em ngày em đánh rơi nụ cười vào anh
[00:07.50]Có nghĩ sau này em sẽ chờ
[00:13.00]Và vô tư cho đi hết những ngây thơ
[00:18.50]Anh vẫn gọi em là nàng thơ của riêng anh''',
    ),

    // ================= RAP / HIP-HOP =================
    Track(
      id: 'rap_1',
      title: 'Mang Tiền Về Cho Mẹ',
      artist: 'Đen Vâu ft. Nguyên Thảo',
      album: 'Single 2021',
      coverUrl: 'https://picsum.photos/seed/mangtienvechome/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-13.mp3',
      duration: Duration(minutes: 6, seconds: 45),
      genre: MusicGenre.rapHipHop,
      moods: [MoodType.reflective, MoodType.happy],
      playCount: 18600000,
      isTrendingVn: true,
      lrcLyrics: '''[00:02.00]Mang tiền về cho mẹ đừng mang ưu phiền về cho mẹ
[00:07.50]Những đứa trẻ rồi sẽ lớn và đi qua những ngày giông bão
[00:13.00]Chỉ mong sao nụ cười mẹ luôn nở trên môi''',
    ),
    Track(
      id: 'rap_2',
      title: 'Ngủ Một Mình',
      artist: 'HIEUTHUHAI ft. Negav',
      album: 'Ai Cũng Phải Bắt Đầu Từ Đâu Đó',
      coverUrl: 'https://picsum.photos/seed/ngumotminh/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-14.mp3',
      duration: Duration(minutes: 3, seconds: 12),
      genre: MusicGenre.rapHipHop,
      moods: [MoodType.workout, MoodType.reflective],
      playCount: 15200000,
      isViralSocial: true,
      lrcLyrics: '''[00:02.00]Đêm nay lại một mình trên con phố quen
[00:06.50]Ánh đèn vàng hắt hiu qua khung cửa sổ
[00:11.00]Ngủ một mình hay là nhớ một hình bóng''',
    ),

    // ================= EDM =================
    Track(
      id: 'edm_1',
      title: 'Faded',
      artist: 'Alan Walker',
      album: 'Different World',
      coverUrl: 'https://picsum.photos/seed/faded_aw/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-15.mp3',
      duration: Duration(minutes: 3, seconds: 32),
      genre: MusicGenre.edm,
      moods: [MoodType.workout, MoodType.focus],
      playCount: 25400000,
      isTrendingGlobal: true,
      lrcLyrics: '''[00:02.00]You were the shadow to my light
[00:06.50]Did you feel us another start
[00:11.00]Where are you now was it all in my fantasy''',
    ),

    // ================= LO-FI & FOCUS ZONE =================
    Track(
      id: 'lofi_1',
      title: 'Saigon Rainy Midnight',
      artist: 'Chillhop Saigon',
      album: 'Lo-fi Chill Sessions',
      coverUrl: 'https://picsum.photos/seed/lofi_saigon/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-16.mp3',
      duration: Duration(minutes: 3, seconds: 50),
      genre: MusicGenre.lofi,
      moods: [MoodType.focus, MoodType.sleep],
      lofiCategory: 'Lo-fi Chill',
      playCount: 6400000,
      lrcLyrics: '''[00:02.00](Instrumental Lo-fi Beats - Thả lỏng tâm trí và tập trung)
[00:15.00](Tiếng piano ấm áp hòa cùng nhịp trống nhẹ nhàng)''',
    ),
    Track(
      id: 'lofi_2',
      title: 'Pomodoro Deep Work',
      artist: 'Kaito Beats',
      album: 'Study Beats Vol. 4',
      coverUrl: 'https://picsum.photos/seed/lofi_study/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-17.mp3',
      duration: Duration(minutes: 4, seconds: 12),
      genre: MusicGenre.lofi,
      moods: [MoodType.focus],
      lofiCategory: 'Study Beats',
      playCount: 5100000,
    ),
    Track(
      id: 'lofi_3',
      title: 'Late Night Flutter Code',
      artist: 'DevFlow',
      album: 'Coding Flow',
      coverUrl: 'https://picsum.photos/seed/lofi_coding/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-2.mp3',
      duration: Duration(minutes: 3, seconds: 45),
      genre: MusicGenre.lofi,
      moods: [MoodType.focus],
      lofiCategory: 'Coding Flow',
      playCount: 4800000,
    ),
    Track(
      id: 'lofi_4',
      title: 'Dalat Pine Mist',
      artist: 'Mơ Acoustic',
      album: 'Night Rain',
      coverUrl: 'https://picsum.photos/seed/lofi_rain/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-6.mp3',
      duration: Duration(minutes: 4, seconds: 5),
      genre: MusicGenre.lofi,
      moods: [MoodType.sleep, MoodType.reflective],
      lofiCategory: 'Night Rain',
      playCount: 5900000,
    ),
    Track(
      id: 'lofi_5',
      title: 'Góc Quán Cà Phê Cũ',
      artist: 'Acoustic Hanoi',
      album: 'Acoustic Cafe',
      coverUrl: 'https://picsum.photos/seed/lofi_cafe/500/500',
      audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-9.mp3',
      duration: Duration(minutes: 3, seconds: 58),
      genre: MusicGenre.lofi,
      moods: [MoodType.focus, MoodType.reflective],
      lofiCategory: 'Acoustic Cafe',
      playCount: 4300000,
    ),
  ];

  static const List<Playlist> defaultPlaylists = [
    Playlist(
      id: 'pl_vn_top',
      name: 'Top Hits V-Pop 2026',
      description: 'Những bản hit V-Pop đình đám nhất bảng xếp hạng tuần này.',
      coverUrl: 'https://picsum.photos/seed/pl_vpop/500/500',
      trackIds: ['vpop_1', 'vpop_2', 'vpop_3', 'vpop_4', 'rap_1', 'ballad_2'],
    ),
    Playlist(
      id: 'pl_global',
      name: 'Global Viral & US-UK',
      description: 'Giai điệu thịnh hành toàn cầu từ US-UK đến K-Pop.',
      coverUrl: 'https://picsum.photos/seed/pl_global/500/500',
      trackIds: ['usuk_1', 'kpop_1', 'kpop_2', 'edm_1', 'usuk_2'],
    ),
    Playlist(
      id: 'pl_lofi_focus',
      name: 'Lo-fi & Deep Focus',
      description: 'Nhạc không lời giúp tăng cường tập trung khi học tập và lập trình.',
      coverUrl: 'https://picsum.photos/seed/pl_lofi/500/500',
      trackIds: ['lofi_1', 'lofi_2', 'lofi_3', 'lofi_4', 'lofi_5'],
    ),
    Playlist(
      id: 'pl_indie_chill',
      name: 'Indie & Ballad Đêm Muộn',
      description: 'Những bản nhạc nhẹ nhàng cho buổi tối thư giãn.',
      coverUrl: 'https://picsum.photos/seed/pl_indie/500/500',
      trackIds: ['indie_1', 'indie_2', 'ballad_1', 'ballad_2', 'rap_2'],
    ),
  ];

  static const List<AmbientSound> defaultAmbientSounds = [
    AmbientSound(
      id: 'amb_rain',
      name: 'Tiếng mưa rơi',
      iconName: 'rain',
      audioUrl: 'https://actions.google.com/sounds/v1/weather/rain_heavy_loud.ogg',
      volume: 0.6,
    ),
    AmbientSound(
      id: 'amb_cafe',
      name: 'Quán cà phê',
      iconName: 'cafe',
      audioUrl: 'https://actions.google.com/sounds/v1/ambiences/coffee_shop.ogg',
      volume: 0.45,
    ),
    AmbientSound(
      id: 'amb_fire',
      name: 'Lửa trại',
      iconName: 'fire',
      audioUrl: 'https://actions.google.com/sounds/v1/ambiences/fire.ogg',
      volume: 0.55,
    ),
    AmbientSound(
      id: 'amb_white_noise',
      name: 'Tiếng ồn trắng',
      iconName: 'noise',
      audioUrl: 'https://actions.google.com/sounds/v1/weather/wind_medium_steady.ogg',
      volume: 0.35,
    ),
    AmbientSound(
      id: 'amb_vinyl',
      name: 'Tiếng đĩa than',
      iconName: 'vinyl',
      audioUrl: 'https://actions.google.com/sounds/v1/ambiences/warm_evening_outdoors.ogg',
      volume: 0.4,
    ),
  ];

  static const List<String> trendingKeywords = [
    'Sơn Tùng M-TP',
    'Chạy Ngay Đi',
    'Lo-fi Chill',
    'NewJeans',
    'Đen Vâu',
    'Ballad Việt',
    'Blinding Lights',
    'Coding Flow',
  ];
}
